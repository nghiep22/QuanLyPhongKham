import type { NextFunction, Request, Response } from 'express';
import { Router } from 'express';
import { z } from 'zod';
import { HttpError } from '../../shared/http/errors.js';
import type { PrincipalAuthenticator } from '../identity/index.js';
import { DeliveryService } from './delivery.service.js';

const filter = z.object({
  kind: z.enum(['OUTBOX', 'NOTIFICATION']).default('OUTBOX'),
  state: z.enum(['DEAD', 'RETRYING']).default('DEAD'),
  page: z.coerce.number().int().min(1).max(100).default(1),
  pageSize: z.coerce.number().int().min(1).max(100).default(25),
}).strict();
const retry = z.object({ reason: z.string().trim().min(10).max(500) }).strict();
function route(handler: (request: Request, response: Response) => Promise<void>) {
  return (request: Request, response: Response, next: NextFunction) => void handler(request, response).catch(next);
}
async function actor(request: Request, auth: PrincipalAuthenticator) {
  const authorization = request.header('authorization');
  if (!authorization?.startsWith('Bearer ')) throw new HttpError(401, 'ACCESS_TOKEN_REQUIRED', 'Yêu cầu access token.');
  return auth.authenticate(authorization.slice(7));
}
function success(response: Response, data: unknown) {
  response.set('Cache-Control', 'private, no-store').json({ data, meta: {}, requestId: response.locals.requestId });
}

export function createDeliveryRouter(auth: PrincipalAuthenticator, service: DeliveryService) {
  const router = Router();
  router.get('/delivery/workspace', route(async (request, response) => {
    const parsed = filter.safeParse(request.query);
    if (!parsed.success) throw new HttpError(400, 'VALIDATION_ERROR', 'Bộ lọc xử lý nền không hợp lệ.');
    success(response, await service.workspace(await actor(request, auth), parsed.data, response.locals.requestId));
  }));
  router.post('/delivery/outbox/:eventId/retry', route(async (request, response) => {
    const eventId = z.guid().safeParse(request.params.eventId);
    const body = retry.safeParse(request.body);
    if (!eventId.success || !body.success) throw new HttpError(400, 'VALIDATION_ERROR', 'Mã sự kiện hoặc lý do gửi lại không hợp lệ.');
    success(response, await service.retryOutbox(await actor(request, auth), eventId.data, body.data.reason,
      response.locals.requestId));
  }));
  router.post('/delivery/notifications/:notificationId/retry', route(async (request, response) => {
    const notificationId = z.guid().safeParse(request.params.notificationId);
    const body = retry.safeParse(request.body);
    if (!notificationId.success || !body.success) throw new HttpError(400, 'VALIDATION_ERROR', 'Mã thông báo hoặc lý do gửi lại không hợp lệ.');
    success(response, await service.retryNotification(await actor(request, auth), notificationId.data, body.data.reason,
      response.locals.requestId));
  }));
  router.post('/delivery/notifications/:notificationId/resolve', route(async (request, response) => {
    const notificationId = z.guid().safeParse(request.params.notificationId);
    const body = retry.safeParse(request.body);
    if (!notificationId.success || !body.success) throw new HttpError(400, 'VALIDATION_ERROR', 'Mã thông báo hoặc lý do đóng không hợp lệ.');
    success(response, await service.resolveNotification(await actor(request, auth), notificationId.data, body.data.reason,
      response.locals.requestId));
  }));
  return router;
}
