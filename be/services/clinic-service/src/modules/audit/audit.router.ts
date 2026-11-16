import type { NextFunction, Request, Response } from 'express';
import { Router } from 'express';
import { z } from 'zod';
import { HttpError } from '../../shared/http/errors.js';
import type { PrincipalAuthenticator } from '../identity/index.js';
import { AuditService } from './audit.service.js';

const query = z.object({
  branchPublicId: z.guid(), from: z.iso.date(), to: z.iso.date(),
  actionCode: z.string().regex(/^[A-Z0-9_]{3,100}$/).optional(),
  page: z.coerce.number().int().min(1).max(100).default(1),
  pageSize: z.coerce.number().int().min(1).max(100).default(50),
}).strict().refine((value) => value.from <= value.to && value.to < '9999-12-31' &&
  (Date.parse(`${value.to}T00:00:00Z`) - Date.parse(`${value.from}T00:00:00Z`)) / 86_400_000 <= 30,
  { path: ['to'], message: 'Khoảng ngày không được vượt quá 31 ngày.' });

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

export function createAuditRouter(auth: PrincipalAuthenticator, service: AuditService) {
  const router = Router();
  router.get('/audit/branches', route(async (request, response) => {
    success(response, await service.branches(await actor(request, auth), response.locals.requestId));
  }));
  router.get('/audit/events', route(async (request, response) => {
    const parsed = query.safeParse(request.query);
    if (!parsed.success) throw new HttpError(400, 'VALIDATION_ERROR', 'Bộ lọc nhật ký không hợp lệ.', {
      fields: parsed.error.issues.map((item) => ({ path: item.path.join('.'), message: item.message })),
    });
    success(response, await service.events(await actor(request, auth), parsed.data, response.locals.requestId));
  }));
  return router;
}
