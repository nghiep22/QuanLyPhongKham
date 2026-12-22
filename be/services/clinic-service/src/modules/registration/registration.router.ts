import type { NextFunction, Request, Response } from 'express';
import { Router } from 'express';
import { z } from 'zod';
import { HttpError } from '../../shared/http/errors.js';
import type { PrincipalAuthenticator } from '../identity/index.js';
import { RegistrationService } from './registration.service.js';
import { money } from '../../shared/http/decimal-amounts.js';

const uuid = z.string().regex(/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i);
const branch = z.object({ branchPublicId: uuid }).strict();
const branchSearch = branch.extend({ query: z.string().trim().max(100).optional() }).strict();
const callNext = branch.extend({ arrivalChannel: z.enum(['DIRECT', 'ONLINE']) }).strict();
const issue = branch.extend({ appointmentPublicId: uuid.nullable().optional(),
  displayName: z.string().trim().min(2).max(200).nullable().optional(),
  identityLast4: z.string().regex(/^\d{4}$/).nullable().optional() }).strict();
const paymentMethod = z.enum(['CASH', 'CARD', 'BANK_TRANSFER', 'EWALLET', 'OTHER']);
const servicePayment = z.object({ method: paymentMethod,
  expectedAmount: z.number().nonnegative().max(99999999999999).optional(),
  externalTransactionId: z.string().trim().min(1).max(150).nullable().optional() }).strict()
  .refine((value) => value.method === 'CASH' || Boolean(value.externalTransactionId),
    'Cần mã giao dịch cho khoản thanh toán không dùng tiền mặt.');
const register = z.object({ patientPublicId: uuid, doctorPublicId: uuid.nullable().optional(),
  expectedAmount: z.number().nonnegative().max(99999999999999).optional(),
  roomPublicId: uuid.nullable().optional(), servicePublicId: uuid.nullable().optional(),
  chiefComplaint: z.string().trim().max(1000).nullable().optional(),
  priorityLevel: z.number().int().min(0).max(9).default(0), paymentMethod,
  externalTransactionId: z.string().trim().min(1).max(150).nullable().optional() }).strict()
  .refine((value) => value.paymentMethod === 'CASH' || Boolean(value.externalTransactionId),
    'Cần mã giao dịch cho khoản thanh toán không dùng tiền mặt.');
const reason = z.object({ reason: z.string().trim().min(10).max(500) }).strict();
const refund = reason.extend({ amount: z.number().positive(), method: paymentMethod,
  externalTransactionId: z.string().trim().min(1).max(150).nullable().optional() }).strict()
  .refine((value) => value.method === 'CASH' || Boolean(value.externalTransactionId),
    'Cần mã giao dịch hoàn tiền.');

function validate<T>(schema: z.ZodType<T>, value: unknown): T {
  const result = schema.safeParse(value);
  if (!result.success) throw new HttpError(400, 'VALIDATION_ERROR', 'Dữ liệu đăng ký khám không hợp lệ.', {
    fields: result.error.issues.map((item) => ({ path: item.path.join('.'), message: item.message })),
  });
  return result.data;
}
function asyncRoute(handler: (request: Request, response: Response) => Promise<void>) {
  return (request: Request, response: Response, next: NextFunction) => void handler(request, response).catch(next);
}
async function actor(request: Request, auth: PrincipalAuthenticator) {
  const token = request.header('authorization');
  if (!token?.startsWith('Bearer ')) throw new HttpError(401, 'ACCESS_TOKEN_REQUIRED', 'Yêu cầu access token.');
  return auth.authenticate(token.slice(7));
}
function key(request: Request) {
  const value = request.header('idempotency-key');
  if (!value) throw new HttpError(400, 'IDEMPOTENCY_KEY_REQUIRED', 'Yêu cầu Idempotency-Key.');
  return validate(uuid, value);
}
function success(response: Response, data: unknown, meta: object = {}) {
  response.set('Cache-Control', 'no-store').json({ data, meta, requestId: response.locals.requestId });
}

export function createRegistrationRouter(auth: PrincipalAuthenticator, service: RegistrationService) {
  const router = Router();
  router.get('/reception/medicine-payments', asyncRoute(async (request, response) => {
    const input = validate(branch.extend({ prescriptionPublicId: uuid.optional() }), request.query);
    success(response, await service.medicinePayments(await actor(request, auth), input.branchPublicId,
      input.prescriptionPublicId ?? null, response.locals.requestId));
  }));
  router.post('/reception/medicine-payments/:dispensationId/pay', asyncRoute(async (request, response) => {
    const input = validate(servicePayment.safeExtend({ expectedAmount: money }), request.body);
    success(response, await service.payMedicine(await actor(request, auth), validate(uuid, request.params.dispensationId),
      input, key(request), response.locals.requestId));
  }));
  router.post('/reception/medicine-payments/:dispensationId/refund', asyncRoute(async (request, response) => {
    const input = validate(refund.safeExtend({ paymentPublicId: uuid, amount: money.refine((value) => value > 0) }), request.body);
    success(response, await service.refundMedicine(await actor(request, auth), validate(uuid, request.params.dispensationId),
      input, key(request), response.locals.requestId));
  }));
  router.post('/dispensations/:dispensationId/handover', asyncRoute(async (request, response) => {
    const input = validate(z.object({ paymentReceiptChecked: z.literal(true), receiptNumber: z.string().trim().min(1).max(40),
      allergyOverrideReason: z.string().trim().min(10).max(500).nullable().optional() }).strict(), request.body);
    success(response, await service.handoverMedicine(await actor(request, auth), validate(uuid, request.params.dispensationId),
      input.receiptNumber, response.locals.requestId, input.allergyOverrideReason));
  }));
  router.get('/reception/service-prepayments', asyncRoute(async (request, response) => {
    const input = validate(branchSearch, request.query);
    const { items, limit, truncated } = await service.servicePrepayments(await actor(request, auth), input.branchPublicId,
      input.query, response.locals.requestId);
    success(response, items, { limit, truncated });
  }));
  router.post('/reception/service-prepayments/:serviceId/pay', asyncRoute(async (request, response) => {
    const input = validate(servicePayment, request.body);
    success(response, await service.recordServicePrepayment(await actor(request, auth),
      validate(uuid, request.params.serviceId), input, key(request), response.locals.requestId));
  }));
  router.get('/reception/arrivals', asyncRoute(async (request, response) => {
    const input = validate(branch, request.query);
    success(response, await service.list(await actor(request, auth), input.branchPublicId, response.locals.requestId));
  }));
  router.post('/reception/arrivals', asyncRoute(async (request, response) => {
    const input = validate(issue, request.body);
    response.status(201);
    success(response, await service.issue(await actor(request, auth), input, key(request), response.locals.requestId));
  }));
  router.post('/reception/arrivals/call-next', asyncRoute(async (request, response) => {
    const input = validate(callNext, request.body);
    success(response, await service.callNext(await actor(request, auth), input.branchPublicId,
      input.arrivalChannel, response.locals.requestId));
  }));
  router.post('/reception/arrivals/:arrivalId/recall', asyncRoute(async (request, response) => {
    success(response, await service.recall(await actor(request, auth), validate(uuid, request.params.arrivalId),
      response.locals.requestId));
  }));
  router.post('/reception/arrivals/:arrivalId/defer', asyncRoute(async (request, response) => {
    success(response, await service.defer(await actor(request, auth), validate(uuid, request.params.arrivalId),
      response.locals.requestId));
  }));
  router.post('/reception/arrivals/:arrivalId/register', asyncRoute(async (request, response) => {
    const input = validate(register, request.body);
    success(response, await service.register(await actor(request, auth), validate(uuid, request.params.arrivalId),
      input, key(request), response.locals.requestId));
  }));
  router.post('/reception/arrivals/:arrivalId/cancel', asyncRoute(async (request, response) => {
    const input = validate(reason, request.body);
    success(response, await service.cancel(await actor(request, auth), validate(uuid, request.params.arrivalId),
      input.reason, response.locals.requestId));
  }));
  router.post('/reception/arrivals/:arrivalId/refund', asyncRoute(async (request, response) => {
    const input = validate(refund, request.body);
    success(response, await service.refund(await actor(request, auth), validate(uuid, request.params.arrivalId),
      input, key(request), response.locals.requestId));
  }));
  return router;
}
