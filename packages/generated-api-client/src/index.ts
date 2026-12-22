export type ApiClientOptions = {
  baseUrl: string;
  webPortal?: 'admin' | 'patient';
  getAccessToken?: () => Promise<string | null>;
};

export function createApiClient(options: ApiClientOptions) {
  async function request<T>(path: string, init: RequestInit = {}): Promise<T> {
    const accessToken = await options.getAccessToken?.();
    let response: Response;
    try {
      response = await fetch(`${options.baseUrl}${path}`, {
        credentials: 'include',
        ...init,
        headers: {
          'content-type': 'application/json',
          ...(options.webPortal && path.startsWith('/api/v1/auth/') ? { 'x-clinic-portal': options.webPortal } : {}),
          ...(accessToken ? { authorization: `Bearer ${accessToken}` } : {}),
          ...init.headers,
        },
      });
    } catch (cause) {
      throw new ApiNetworkError(cause);
    }

    if (!response.ok) {
      const body = await response.json().catch(() => undefined) as
        | { error?: { code?: string; message?: string }; requestId?: string }
        | undefined;
      throw new ApiClientError(
        response.status,
        body?.error?.code ?? 'HTTP_ERROR',
        body?.error?.message ?? `Hệ thống báo lỗi (mã ${response.status}).`,
        body?.requestId ?? response.headers.get('x-request-id') ?? undefined,
      );
    }

    return response.json() as Promise<T>;
  }

  return {
    request,
    auth: {
      login: (body: import('@clinic/generated-api-types').LoginRequest) =>
        request<import('@clinic/generated-api-types').AuthResponse>('/api/v1/auth/login', {
          method: 'POST',
          body: JSON.stringify(body),
        }),
      refresh: (body: import('@clinic/generated-api-types').RefreshRequest = {}) =>
        request<import('@clinic/generated-api-types').AuthResponse>('/api/v1/auth/refresh', {
          method: 'POST',
          body: JSON.stringify(body),
        }),
      logout: (body: import('@clinic/generated-api-types').RefreshRequest = {}) =>
        request<import('@clinic/generated-api-types').LogoutResponse>('/api/v1/auth/logout', {
          method: 'POST',
          body: JSON.stringify(body),
        }),
      logoutAll: () =>
        request<import('@clinic/generated-api-types').LogoutAllResponse>('/api/v1/auth/logout-all', {
          method: 'POST',
        }),
      changePassword: (body: import('@clinic/generated-api-types').ChangePasswordRequest) =>
        request<import('@clinic/generated-api-types').PasswordChangedResponse>('/api/v1/auth/password/change', {
          method: 'POST',
          body: JSON.stringify(body),
        }),
      requestPasswordReset: (body: import('@clinic/generated-api-types').ForgotPasswordRequest) =>
        request<import('@clinic/generated-api-types').PasswordResetAcceptedResponse>('/api/v1/auth/password/forgot', {
          method: 'POST',
          body: JSON.stringify(body),
        }),
      resetPassword: (body: import('@clinic/generated-api-types').ResetPasswordRequest) =>
        request<import('@clinic/generated-api-types').PasswordChangedResponse>('/api/v1/auth/password/reset', {
          method: 'POST',
          body: JSON.stringify(body),
        }),
      requestPatientRegistration: (
        body: import('@clinic/generated-api-types').PatientRegistrationRequest,
        idempotencyKey: string,
      ) => request<import('@clinic/generated-api-types').PatientRegistrationAcceptedResponse>(
        '/api/v1/auth/patient-registration/request',
        {
          method: 'POST',
          headers: { 'idempotency-key': idempotencyKey },
          body: JSON.stringify(body),
        },
      ),
      verifyPatientRegistration: (
        body: import('@clinic/generated-api-types').PatientRegistrationVerificationRequest,
      ) => request<import('@clinic/generated-api-types').PatientRegistrationCompletedResponse>(
        '/api/v1/auth/patient-registration/verify',
        { method: 'POST', body: JSON.stringify(body) },
      ),
    },
    patientAccess: {
      references: () => request<import('@clinic/generated-api-types').PatientLinkReferenceResponse>(
        '/api/v1/patient-access/reference-data',
      ),
      get: () => request<import('@clinic/generated-api-types').PatientAccessResponse>(
        '/api/v1/patient-access',
      ),
      requestLink: (body: import('@clinic/generated-api-types').CreatePatientLinkRequest, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').PatientLinkRequestAcceptedResponse>(
          '/api/v1/patient-access/requests',
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) },
        ),
      cancelRequest: (requestId: string) =>
        request<import('@clinic/generated-api-types').PatientLinkCancelledResponse>(
          `/api/v1/patient-access/requests/${encodeURIComponent(requestId)}`,
          { method: 'DELETE' },
        ),
      revokeLink: (linkId: string, body: import('@clinic/generated-api-types').PatientLinkReasonRequest) =>
        request<import('@clinic/generated-api-types').PatientLinkRevokedResponse>(
          `/api/v1/patient-access/links/${encodeURIComponent(linkId)}`,
          { method: 'DELETE', body: JSON.stringify(body) },
        ),
    },
    patientLinkAdmin: {
      references: () => request<import('@clinic/generated-api-types').PatientLinkReferenceResponse>(
        '/api/v1/admin/patient-link-requests/reference-data',
      ),
      list: (query: {
        branchPublicId: string;
        status?: import('@clinic/generated-api-types').PatientLinkRequestStatus;
        page?: number;
        pageSize?: number;
      }) => {
        const search = new URLSearchParams();
        Object.entries(query).forEach(([key, value]) => {
          if (value !== undefined && value !== '') search.set(key, String(value));
        });
        return request<import('@clinic/generated-api-types').StaffPatientLinkRequestListResponse>(
          `/api/v1/admin/patient-link-requests?${search.toString()}`,
        );
      },
      decide: (requestId: string, body: import('@clinic/generated-api-types').PatientLinkDecisionRequest,
        rowVersion: string) => request<import('@clinic/generated-api-types').PatientLinkDecisionResponse>(
        `/api/v1/admin/patient-link-requests/${encodeURIComponent(requestId)}/decision`,
        { method: 'POST', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
      ),
      revokeLink: (linkId: string, body: import('@clinic/generated-api-types').PatientLinkReasonRequest) =>
        request<import('@clinic/generated-api-types').PatientLinkRevokedResponse>(
          `/api/v1/admin/patient-links/${encodeURIComponent(linkId)}`,
          { method: 'DELETE', body: JSON.stringify(body) },
        ),
    },
    publicCatalog: {
      doctorPortraitUrl: (doctorId: string, revision?: string) =>
        `${options.baseUrl}/api/v1/public/doctors/${encodeURIComponent(doctorId)}/portrait${revision ? `?v=${encodeURIComponent(revision)}` : ''}`,
      queueBoard: (branchPublicId: string) => request<import('@clinic/generated-api-types').PublicQueueBoardResponse>(
        `/api/v1/public/queue-board?${new URLSearchParams({ branchPublicId }).toString()}`,
      ),
      branches: () => request<import('@clinic/generated-api-types').PublicBranchListResponse>(
        '/api/v1/public/branches',
      ),
      specialties: () => request<import('@clinic/generated-api-types').PublicSpecialtyListResponse>(
        '/api/v1/public/specialties',
      ),
      services: (query: { branchPublicId: string; specialtyPublicId?: string; query?: string }) => {
        const search = new URLSearchParams();
        Object.entries(query).forEach(([key, value]) => {
          if (value !== undefined && value !== '') search.set(key, value);
        });
        return request<import('@clinic/generated-api-types').PublicServiceListResponse>(
          `/api/v1/public/services?${search.toString()}`,
        );
      },
      doctors: (query: {
        branchPublicId?: string; specialtyPublicId?: string; servicePublicId?: string; query?: string;
      } = {}) => {
        const search = new URLSearchParams();
        Object.entries(query).forEach(([key, value]) => {
          if (value !== undefined && value !== '') search.set(key, value);
        });
        const suffix = search.size ? `?${search.toString()}` : '';
        return request<import('@clinic/generated-api-types').PublicDoctorListResponse>(
          `/api/v1/public/doctors${suffix}`,
        );
      },
      availability: (query: {
        branchPublicId: string; servicePublicId: string; doctorPublicId?: string; fromDate: string; toDate: string;
      }) => request<import('@clinic/generated-api-types').AvailabilityListResponse>(
        `/api/v1/public/availability?${new URLSearchParams(Object.entries(query)
          .filter(([, value]) => value !== undefined) as Array<[string, string]>).toString()}`,
      ),
    },
    appointments: {
      list: () => request<import('@clinic/generated-api-types').AppointmentListResponse>('/api/v1/appointments'),
      book: (body: import('@clinic/generated-api-types').BookAppointmentRequest, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').AppointmentResponse>('/api/v1/appointments', {
          method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body),
        }),
      reschedule: (appointmentId: string, body: import('@clinic/generated-api-types').RescheduleAppointmentRequest,
        idempotencyKey: string) => request<import('@clinic/generated-api-types').AppointmentResponse>(
        `/api/v1/appointments/${encodeURIComponent(appointmentId)}/reschedule`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) },
      ),
      cancel: (appointmentId: string, body: import('@clinic/generated-api-types').AppointmentReasonRequest) =>
        request<import('@clinic/generated-api-types').AppointmentResponse>(
          `/api/v1/appointments/${encodeURIComponent(appointmentId)}/cancel`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
    },
    appointmentAdmin: {
      availability: (branchPublicId: string, servicePublicId: string, serviceDate: string) =>
        request<import('@clinic/generated-api-types').AvailabilityListResponse>(
          `/api/v1/admin/appointments/availability?${new URLSearchParams({ branchPublicId, servicePublicId, serviceDate })}`,
        ),
      list: (query: { branchPublicId: string; serviceDate: string;
        status?: import('@clinic/generated-api-types').AppointmentStatus; query?: string; endDate?: string; overdueOnly?: boolean }) => {
        const search = new URLSearchParams();
        Object.entries(query).forEach(([name, value]) => { if (value) search.set(name, String(value)); });
        return request<import('@clinic/generated-api-types').AppointmentListResponse>(
          `/api/v1/admin/appointments?${search.toString()}`,
        );
      },
      book: (body: import('@clinic/generated-api-types').BookStaffAppointmentRequest, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').AppointmentResponse>('/api/v1/admin/appointments', {
          method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body),
        }),
      confirm: (appointmentId: string) => request<import('@clinic/generated-api-types').AppointmentResponse>(
        `/api/v1/admin/appointments/${encodeURIComponent(appointmentId)}/confirm`, { method: 'POST' },
      ),
      reschedule: (appointmentId: string, body: import('@clinic/generated-api-types').RescheduleAppointmentRequest,
        idempotencyKey: string) => request<import('@clinic/generated-api-types').AppointmentResponse>(
        `/api/v1/admin/appointments/${encodeURIComponent(appointmentId)}/reschedule`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) },
      ),
      cancel: (appointmentId: string, body: import('@clinic/generated-api-types').AppointmentReasonRequest) =>
        request<import('@clinic/generated-api-types').AppointmentResponse>(
          `/api/v1/admin/appointments/${encodeURIComponent(appointmentId)}/cancel`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      noShow: (appointmentId: string, body: import('@clinic/generated-api-types').OptionalAppointmentReasonRequest = {}) =>
        request<import('@clinic/generated-api-types').AppointmentResponse>(
          `/api/v1/admin/appointments/${encodeURIComponent(appointmentId)}/no-show`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
    },
    scheduling: {
      slots: (branchPublicId: string, serviceDate: string) =>
        request<import('@clinic/generated-api-types').ScheduleSlotListResponse>(
          `/api/v1/schedules/slots?${new URLSearchParams({ branchPublicId, serviceDate }).toString()}`,
        ),
      timeOff: (branchPublicId?: string) => request<import('@clinic/generated-api-types').DoctorTimeOffListResponse>(
        `/api/v1/schedules/time-off${branchPublicId ? `?${new URLSearchParams({ branchPublicId }).toString()}` : ''}`,
      ),
      requestTimeOff: (body: import('@clinic/generated-api-types').RequestDoctorTimeOff) =>
        request<import('@clinic/generated-api-types').CreatedScheduleResponse>('/api/v1/schedules/time-off',
          { method: 'POST', body: JSON.stringify(body) }),
      approveTimeOff: (timeOffId: string) => request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
        `/api/v1/schedules/time-off/${encodeURIComponent(timeOffId)}/approve`, { method: 'POST' },
      ),
      rejectTimeOff: (timeOffId: string, reason: string) =>
        request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
          `/api/v1/schedules/time-off/${encodeURIComponent(timeOffId)}/reject`,
          { method: 'POST', body: JSON.stringify({ reason }) },
        ),
      cancelTimeOff: (timeOffId: string) => request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
        `/api/v1/schedules/time-off/${encodeURIComponent(timeOffId)}/cancel`, { method: 'POST' },
      ),
      mine: () => request<import('@clinic/generated-api-types').DoctorWorkingSchedulesResponse>(
        '/api/v1/schedules/mine',
      ),
      get: (branchPublicId: string) => request<import('@clinic/generated-api-types').SchedulingResponse>(
        `/api/v1/schedules?${new URLSearchParams({ branchPublicId }).toString()}`,
      ),
      create: (body: import('@clinic/generated-api-types').CreateWorkingScheduleRequest) =>
        request<import('@clinic/generated-api-types').CreatedScheduleResponse>('/api/v1/schedules', {
          method: 'POST', body: JSON.stringify(body),
        }),
      update: (scheduleId: string, body: import('@clinic/generated-api-types').UpdateWorkingScheduleRequest) =>
        request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
          `/api/v1/schedules/${encodeURIComponent(scheduleId)}`,
          { method: 'PUT', body: JSON.stringify(body) },
        ),
      delete: (scheduleId: string, rowVersion: string) =>
        request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
          `/api/v1/schedules/${encodeURIComponent(scheduleId)}`,
          { method: 'DELETE', body: JSON.stringify({ rowVersion }) },
        ),
      confirm: (scheduleId: string) => request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
        `/api/v1/schedules/${encodeURIComponent(scheduleId)}/confirm`, { method: 'POST' },
      ),
      reject: (scheduleId: string, reason: string) => request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
        `/api/v1/schedules/${encodeURIComponent(scheduleId)}/reject`,
        { method: 'POST', body: JSON.stringify({ reason }) },
      ),
      publish: (scheduleId: string) => request<import('@clinic/generated-api-types').CreatedScheduleResponse>(
        `/api/v1/schedules/${encodeURIComponent(scheduleId)}/publish`, { method: 'POST' },
      ),
      generateSlots: (scheduleId: string, body: import('@clinic/generated-api-types').GenerateSlotsRequest) =>
        request<import('@clinic/generated-api-types').GeneratedSlotsResponse>(
          `/api/v1/schedules/${encodeURIComponent(scheduleId)}/generate-slots`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
    },
    reception: {
      branches: () => request<import('@clinic/generated-api-types').ReceptionBranchListResponse>(
        '/api/v1/reception/branches',
      ),
      get: (branchPublicId: string) => request<import('@clinic/generated-api-types').ReceptionWorkspaceResponse>(
        `/api/v1/reception?${new URLSearchParams({ branchPublicId }).toString()}`,
      ),
      searchPatients: (branchPublicId: string, query: string) =>
        request<import('@clinic/generated-api-types').ReceptionPatientListResponse>(
          `/api/v1/reception/patients?${new URLSearchParams({ branchPublicId, query }).toString()}`,
        ),
      checkIn: (appointmentId: string, body: import('@clinic/generated-api-types').AppointmentCheckInRequest,
        idempotencyKey: string) => request<import('@clinic/generated-api-types').QueueCommandResponse>(
        `/api/v1/check-ins/appointments/${encodeURIComponent(appointmentId)}`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) },
      ),
      createWalkIn: (body: import('@clinic/generated-api-types').CreateWalkInRequest, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').QueueCommandResponse>('/api/v1/check-ins/walk-ins', {
          method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body),
        }),
      callNext: (body: import('@clinic/generated-api-types').CallNextQueueRequest) =>
        request<import('@clinic/generated-api-types').NullableQueueCommandResponse>('/api/v1/queues/call-next', {
          method: 'POST', body: JSON.stringify(body),
        }),
      skip: (ticketId: string, body: import('@clinic/generated-api-types').QueueActionRequest) =>
        request<import('@clinic/generated-api-types').QueueActionResponse>(
          `/api/v1/queues/${encodeURIComponent(ticketId)}/skip`, { method: 'POST', body: JSON.stringify(body) }),
      recall: (ticketId: string, body: import('@clinic/generated-api-types').QueueActionRequest) =>
        request<import('@clinic/generated-api-types').QueueActionResponse>(
          `/api/v1/queues/${encodeURIComponent(ticketId)}/recall`, { method: 'POST', body: JSON.stringify(body) }),
      changeSession: (body: import('@clinic/generated-api-types').QueueSessionActionRequest) =>
        request<import('@clinic/generated-api-types').QueueSessionResponse>('/api/v1/queues/session', {
          method: 'POST', body: JSON.stringify(body),
        }),
      cancelEncounter: (encounterId: string, body: import('@clinic/generated-api-types').EncounterCancellationRequest) =>
        request<import('@clinic/generated-api-types').EncounterCancellationResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/cancel`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
    },
    registration: {
      medicinePayments: (branchPublicId: string, prescriptionPublicId?: string) =>
        request<import('@clinic/generated-api-types').MedicinePaymentOrderListResponse>(
          `/api/v1/reception/medicine-payments?${new URLSearchParams({ branchPublicId, ...(prescriptionPublicId ? { prescriptionPublicId } : {}) })}`),
      payMedicine: (dispensationId: string, body: import('@clinic/generated-api-types').MedicinePaymentRequest, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').MedicinePaymentActionResponse>(
          `/api/v1/reception/medicine-payments/${encodeURIComponent(dispensationId)}/pay`,
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      refundMedicine: (dispensationId: string, body: import('@clinic/generated-api-types').MedicineRefundRequest, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').MedicinePaymentActionResponse>(
          `/api/v1/reception/medicine-payments/${encodeURIComponent(dispensationId)}/refund`,
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      servicePrepayments: (branchPublicId: string, query?: string) =>
        request<import('@clinic/generated-api-types').ServicePrepaymentListResponse>(
          `/api/v1/reception/service-prepayments?${new URLSearchParams({ branchPublicId, ...(query ? { query } : {}) })}`,
        ),
      payService: (serviceId: string, body: import('@clinic/generated-api-types').ServicePrepaymentRequest,
        idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').ServicePrepaymentReceiptResponse>(
          `/api/v1/reception/service-prepayments/${encodeURIComponent(serviceId)}/pay`,
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) },
        ),
      list: (branchPublicId: string) => request<import('@clinic/generated-api-types').RegistrationEnvelope<
        import('@clinic/generated-api-types').Arrival[]>>(
        `/api/v1/reception/arrivals?${new URLSearchParams({ branchPublicId })}`),
      issue: (body: import('@clinic/generated-api-types').IssueArrivalRequest, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').RegistrationEnvelope<import('@clinic/generated-api-types').ArrivalReceipt>>(
          '/api/v1/reception/arrivals',
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      callNext: (branchPublicId: string, arrivalChannel: import('@clinic/generated-api-types').Arrival['arrivalChannel']) => request<import('@clinic/generated-api-types').RegistrationEnvelope<
        import('@clinic/generated-api-types').ArrivalReceipt | null>>(
        '/api/v1/reception/arrivals/call-next', { method: 'POST', body: JSON.stringify({ branchPublicId, arrivalChannel }) }),
      recall: (arrivalId: string) => request<import('@clinic/generated-api-types').RegistrationEnvelope<{ status: 'CALLED' }>>(
        `/api/v1/reception/arrivals/${encodeURIComponent(arrivalId)}/recall`, { method: 'POST' }),
      defer: (arrivalId: string) => request<import('@clinic/generated-api-types').RegistrationEnvelope<{ status: 'WAITING' }>>(
        `/api/v1/reception/arrivals/${encodeURIComponent(arrivalId)}/defer`, { method: 'POST' }),
      register: (arrivalId: string, body: import('@clinic/generated-api-types').RegisterArrivalRequest,
        idempotencyKey: string) => request<import('@clinic/generated-api-types').RegistrationEnvelope<
          import('@clinic/generated-api-types').RegistrationReceipt>>(
          `/api/v1/reception/arrivals/${encodeURIComponent(arrivalId)}/register`,
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      cancel: (arrivalId: string, reason: string) => request<import('@clinic/generated-api-types').RegistrationEnvelope<
        { status: 'CANCELLED' }>>(`/api/v1/reception/arrivals/${encodeURIComponent(arrivalId)}/cancel`,
        { method: 'POST', body: JSON.stringify({ reason }) }),
      refund: (arrivalId: string, body: { amount: number; method: import('@clinic/generated-api-types').RegisterArrivalRequest['paymentMethod'];
        externalTransactionId?: string | null; reason: string }, idempotencyKey: string) =>
        request<import('@clinic/generated-api-types').RegistrationEnvelope<{ publicId: string }>>(
          `/api/v1/reception/arrivals/${encodeURIComponent(arrivalId)}/refund`,
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
    },
    audit: {
      branches: () => request<import('@clinic/generated-api-types').AuditBranchListResponse>('/api/v1/audit/branches'),
      events: (query: { branchPublicId: string; from: string; to: string; actionCode?: string;
        page?: number; pageSize?: number }) => {
        const search = new URLSearchParams();
        Object.entries(query).forEach(([key, value]) => {
          if (value !== undefined && value !== '') search.set(key, String(value));
        });
        return request<import('@clinic/generated-api-types').AuditEventListResponse>(
          `/api/v1/audit/events?${search.toString()}`,
        );
      },
    },
    delivery: {
      workspace: (query: { kind?: 'OUTBOX' | 'NOTIFICATION'; state?: 'DEAD' | 'RETRYING';
        page?: number; pageSize?: number } = {}) => {
        const search = new URLSearchParams();
        Object.entries(query).forEach(([key, value]) => {
          if (value !== undefined) search.set(key, String(value));
        });
        return request<import('@clinic/generated-api-types').DeliveryWorkspaceResponse>(
          `/api/v1/delivery/workspace${search.size ? `?${search.toString()}` : ''}`,
        );
      },
      retryOutbox: (eventId: string, body: import('@clinic/generated-api-types').DeliveryRetryRequest) =>
        request<import('@clinic/generated-api-types').DeliveryRetryResponse>(
          `/api/v1/delivery/outbox/${encodeURIComponent(eventId)}/retry`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      retryNotification: (notificationId: string, body: import('@clinic/generated-api-types').DeliveryRetryRequest) =>
        request<import('@clinic/generated-api-types').DeliveryRetryResponse>(
          `/api/v1/delivery/notifications/${encodeURIComponent(notificationId)}/retry`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      resolveNotification: (notificationId: string, body: import('@clinic/generated-api-types').DeliveryRetryRequest) =>
        request<import('@clinic/generated-api-types').DeliveryResolveResponse>(
          `/api/v1/delivery/notifications/${encodeURIComponent(notificationId)}/resolve`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
    },
    pharmacy: {
      handover: (dispensationId: string, body: import('@clinic/generated-api-types').MedicineHandoverRequest) =>
        request<import('@clinic/generated-api-types').MedicinePaymentActionResponse>(
          `/api/v1/dispensations/${encodeURIComponent(dispensationId)}/handover`, { method: 'POST', body: JSON.stringify(body) }),
      branches: () => request<import('@clinic/generated-api-types').PharmacyBranchListResponse>('/api/v1/pharmacy/branches'),
      workspace: (branchPublicId: string, filter: { query?: string; encounterPublicId?: string } = {}) => request<import('@clinic/generated-api-types').PharmacyWorkspaceResponse>(
        `/api/v1/pharmacy/workspace?${new URLSearchParams({ branchPublicId, ...(filter.query ? { query: filter.query } : {}),
          ...(filter.encounterPublicId ? { encounterPublicId: filter.encounterPublicId } : {}) })}`),
      listDispensingBatches: (dispensationId: string, prescriptionItemId: string, signal?: AbortSignal) =>
        request<import('@clinic/generated-api-types').DispensingBatchListResponse>(
          `/api/v1/dispensations/${encodeURIComponent(dispensationId)}/items/${encodeURIComponent(prescriptionItemId)}/batches`,
          { signal }),
      reconcile: (branchPublicId: string) => request<import('@clinic/generated-api-types').PharmacyReconciliationResponse>(
        `/api/v1/pharmacy/reconciliation?${new URLSearchParams({ branchPublicId })}`),
      getPrescription: (id: string) => request<import('@clinic/generated-api-types').PrescriptionDetailResponse>(
        `/api/v1/prescriptions/${encodeURIComponent(id)}`),
      createMedicine: (body: import('@clinic/generated-api-types').CreateMedicineRequest) =>
        request<import('@clinic/generated-api-types').PharmacyResourceResponse>('/api/v1/pharmacy/medicines',
          { method: 'POST', body: JSON.stringify(body) }),
      createBatch: (body: import('@clinic/generated-api-types').CreateMedicineBatchRequest) =>
        request<import('@clinic/generated-api-types').PharmacyResourceResponse>('/api/v1/pharmacy/batches',
          { method: 'POST', body: JSON.stringify(body) }),
      createLocation: (body: import('@clinic/generated-api-types').CreatePharmacyLocationRequest) =>
        request<import('@clinic/generated-api-types').PharmacyResourceResponse>('/api/v1/pharmacy/locations',
          { method: 'POST', body: JSON.stringify(body) }),
      receive: (body: import('@clinic/generated-api-types').ReceiveStockRequest, idempotencyKey = crypto.randomUUID()) =>
        request<import('@clinic/generated-api-types').PharmacyResourceResponse>('/api/v1/pharmacy/receipts',
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      createPrescription: (encounterId: string, body: import('@clinic/generated-api-types').CreatePrescriptionRequest) =>
        request<import('@clinic/generated-api-types').PrescriptionDetailResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/prescriptions`,
          { method: 'POST', body: JSON.stringify(body) }),
      addItem: (prescriptionId: string, body: import('@clinic/generated-api-types').AddPrescriptionItemRequest) =>
        request<import('@clinic/generated-api-types').PrescriptionDetailResponse>(
          `/api/v1/prescriptions/${encodeURIComponent(prescriptionId)}/items`,
          { method: 'POST', body: JSON.stringify(body) }),
      updateItem: (prescriptionId: string, itemId: string, rowVersion: string,
        body: import('@clinic/generated-api-types').AddPrescriptionItemRequest) =>
        request<import('@clinic/generated-api-types').PrescriptionDetailResponse>(
          `/api/v1/prescriptions/${encodeURIComponent(prescriptionId)}/items/${encodeURIComponent(itemId)}`,
          { method: 'PATCH', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) }),
      removeItem: (prescriptionId: string, itemId: string, rowVersion: string) =>
        request<import('@clinic/generated-api-types').PrescriptionDetailResponse>(
          `/api/v1/prescriptions/${encodeURIComponent(prescriptionId)}/items/${encodeURIComponent(itemId)}`,
          { method: 'DELETE', headers: { 'if-match': `"${rowVersion}"` } }),
      issue: (prescriptionId: string) => request<import('@clinic/generated-api-types').PrescriptionDetailResponse>(
        `/api/v1/prescriptions/${encodeURIComponent(prescriptionId)}/issue`, { method: 'POST' }),
      cancelPrescription: (prescriptionId: string, reason: string) =>
        request<import('@clinic/generated-api-types').PrescriptionDetailResponse>(
          `/api/v1/prescriptions/${encodeURIComponent(prescriptionId)}/cancel`,
          { method: 'POST', body: JSON.stringify({ reason }) }),
      openDispensation: (prescriptionId: string, locationPublicId: string) =>
        request<import('@clinic/generated-api-types').PharmacyResourceResponse>(
          `/api/v1/prescriptions/${encodeURIComponent(prescriptionId)}/dispensations`,
          { method: 'POST', body: JSON.stringify({ locationPublicId }) }),
      dispense: (dispensationId: string, body: import('@clinic/generated-api-types').DispenseItemRequest,
        idempotencyKey = crypto.randomUUID()) =>
        request<import('@clinic/generated-api-types').PharmacyResourceResponse>(
          `/api/v1/dispensations/${encodeURIComponent(dispensationId)}/items`,
          { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      completeDispensation: (dispensationId: string) =>
        request<import('@clinic/generated-api-types').PharmacyStatusResponse>(
          `/api/v1/dispensations/${encodeURIComponent(dispensationId)}/complete`, { method: 'POST' }),
      cancelDispensation: (dispensationId: string, reason: string) =>
        request<import('@clinic/generated-api-types').PharmacyStatusResponse>(
          `/api/v1/dispensations/${encodeURIComponent(dispensationId)}/cancel`,
          { method: 'POST', body: JSON.stringify({ reason }) }),
      reverse: (itemId: string, body: import('@clinic/generated-api-types').ReverseDispensationRequest) =>
        request<import('@clinic/generated-api-types').PharmacyResourceResponse>(
          `/api/v1/pharmacy/dispensation-items/${encodeURIComponent(itemId)}/reverse`,
          { method: 'POST', body: JSON.stringify(body) }),
      returnMedicine: (itemId: string, body: import('@clinic/generated-api-types').MedicineReturnRequest,
        idempotencyKey: string) => request<import('@clinic/generated-api-types').PharmacyResourceResponse>(
        `/api/v1/pharmacy/dispensation-items/${encodeURIComponent(itemId)}/returns`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
    },
    billing: {
      branches: () => request<import('@clinic/generated-api-types').BillingBranchListResponse>(
        '/api/v1/billing/branches'),
      workspace: (branchPublicId: string, filter: { query?: string; encounterPublicId?: string } = {}) => request<import('@clinic/generated-api-types').BillingWorkspaceResponse>(
        `/api/v1/billing/workspace?${new URLSearchParams({ branchPublicId, ...(filter.query ? { query: filter.query } : {}),
          ...(filter.encounterPublicId ? { encounterPublicId: filter.encounterPublicId } : {}) })}`),
      medicineRefunds: (branchPublicId: string) => request<import('@clinic/generated-api-types').MedicineReturnRefundListResponse>(
        `/api/v1/billing/medicine-return-refunds?${new URLSearchParams({ branchPublicId })}`),
      refundMedicineReturn: (dispensationId: string, body: import('@clinic/generated-api-types').MedicineReturnRefundRequest,
        idempotencyKey: string) => request<import('@clinic/generated-api-types').BillingResourceResponse>(
        `/api/v1/billing/medicine-return-refunds/${encodeURIComponent(dispensationId)}`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      serviceRefunds: (branchPublicId: string) => request<import('@clinic/generated-api-types').ServiceRefundListResponse>(
        `/api/v1/billing/service-refunds?${new URLSearchParams({ branchPublicId })}`),
      refundService: (serviceId: string, body: import('@clinic/generated-api-types').ServiceRefundRequest,
        idempotencyKey: string) => request<import('@clinic/generated-api-types').BillingResourceResponse>(
        `/api/v1/billing/service-refunds/${encodeURIComponent(serviceId)}`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      get: (invoiceId: string) => request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
        `/api/v1/invoices/${encodeURIComponent(invoiceId)}`),
      create: (encounterId: string, body: import('@clinic/generated-api-types').CreateInvoiceRequest = {}) =>
        request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/invoices`,
          { method: 'POST', body: JSON.stringify(body) }),
      synchronize: (invoiceId: string) => request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
        `/api/v1/invoices/${encodeURIComponent(invoiceId)}/synchronize`, { method: 'POST' }),
      addItem: (invoiceId: string, body: import('@clinic/generated-api-types').ManualInvoiceItemRequest) =>
        request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
          `/api/v1/invoices/${encodeURIComponent(invoiceId)}/items`,
          { method: 'POST', body: JSON.stringify(body) }),
      setInsurance: (invoiceId: string, body: import('@clinic/generated-api-types').InvoiceInsuranceRequest) =>
        request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
          `/api/v1/invoices/${encodeURIComponent(invoiceId)}/insurance`,
          { method: 'PATCH', body: JSON.stringify(body) }),
      issue: (invoiceId: string, body: import('@clinic/generated-api-types').IssueInvoiceRequest = {},
        idempotencyKey = crypto.randomUUID()) => request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
        `/api/v1/invoices/${encodeURIComponent(invoiceId)}/issue`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      pay: (invoiceId: string, body: import('@clinic/generated-api-types').InvoicePaymentRequest,
        idempotencyKey = crypto.randomUUID()) => request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
        `/api/v1/invoices/${encodeURIComponent(invoiceId)}/payments`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      refund: (allocationId: string, body: import('@clinic/generated-api-types').PaymentRefundRequest,
        idempotencyKey = crypto.randomUUID()) => request<import('@clinic/generated-api-types').BillingResourceResponse>(
        `/api/v1/payment-allocations/${encodeURIComponent(allocationId)}/refunds`,
        { method: 'POST', headers: { 'idempotency-key': idempotencyKey }, body: JSON.stringify(body) }),
      void: (invoiceId: string, body: import('@clinic/generated-api-types').BillingReasonRequest) =>
        request<import('@clinic/generated-api-types').InvoiceDetailResponse>(
          `/api/v1/invoices/${encodeURIComponent(invoiceId)}/void`,
          { method: 'POST', body: JSON.stringify(body) }),
    },
    reports: {
      branches: () => request<import('@clinic/generated-api-types').ReportBranchListResponse>(
        '/api/v1/reports/branches'),
      operations: (branchPublicId: string, from: string, to: string) =>
        request<import('@clinic/generated-api-types').OperationsReportResponse>(
          `/api/v1/reports/operations?${new URLSearchParams({ branchPublicId, from, to })}`),
      revenue: (branchPublicId: string, from: string, to: string) =>
        request<import('@clinic/generated-api-types').RevenueReportResponse>(
          `/api/v1/reports/revenue?${new URLSearchParams({ branchPublicId, from, to })}`),
      inventory: (branchPublicId: string, from: string, to: string) =>
        request<import('@clinic/generated-api-types').InventoryReportResponse>(
          `/api/v1/reports/inventory?${new URLSearchParams({ branchPublicId, from, to })}`),
    },
    clinical: {
      careWorkspace: () => request<import('@clinic/generated-api-types').ClinicalCareWorkspaceResponse>('/api/v1/clinical/care-workspace'),
      branches: () => request<import('@clinic/generated-api-types').ClinicalBranchListResponse>(
        '/api/v1/clinical/branches',
      ),
      nextQueueTicket: (branchPublicId: string) =>
        request<import('@clinic/generated-api-types').DoctorNextQueueTicketResponse>(
          `/api/v1/clinical/queues/next?${new URLSearchParams({ branchPublicId })}`,
        ),
      list: (branchPublicId: string, status?: string, query?: string) => request<import('@clinic/generated-api-types').ClinicalEncounterListResponse>(
        `/api/v1/encounters?${new URLSearchParams({ branchPublicId, ...(status ? { status } : {}), ...(query ? { query } : {}) })}`,
      ),
      get: (encounterId: string) => request<import('@clinic/generated-api-types').ClinicalEncounterResponse>(
        `/api/v1/encounters/${encodeURIComponent(encounterId)}`,
      ),
      queueAction: (encounterId: string, body: { action: 'SKIP' | 'RECALL'; reason: string }) =>
        request<import('@clinic/generated-api-types').QueueActionResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/queue-action`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      start: (encounterId: string, body: import('@clinic/generated-api-types').ClinicalStartRequest) =>
        request<import('@clinic/generated-api-types').ClinicalEncounterResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/start`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      updateNotes: (encounterId: string, body: import('@clinic/generated-api-types').ClinicalNotesRequest,
        rowVersion: string) =>
        request<import('@clinic/generated-api-types').ClinicalEncounterResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/clinical-notes`,
          { method: 'PATCH', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      addVitalSigns: (encounterId: string, body: import('@clinic/generated-api-types').ClinicalVitalSignsRequest) =>
        request<import('@clinic/generated-api-types').ClinicalCommandResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/vital-signs`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      addDiagnosis: (encounterId: string, body: import('@clinic/generated-api-types').ClinicalDiagnosisRequest) =>
        request<import('@clinic/generated-api-types').ClinicalCommandResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/diagnoses`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      updateDiagnosis: (encounterId: string, diagnosisId: string,
        body: import('@clinic/generated-api-types').ClinicalDiagnosisCorrectionRequest, rowVersion: string) =>
        request<import('@clinic/generated-api-types').ClinicalEncounterResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/diagnoses/${encodeURIComponent(diagnosisId)}`,
          { method: 'PATCH', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      cancelServiceOrder: (encounterId: string, serviceId: string,
        body: import('@clinic/generated-api-types').ClinicalServiceCancellationRequest, rowVersion: string) =>
        request<import('@clinic/generated-api-types').ClinicalEncounterResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/services/${encodeURIComponent(serviceId)}/cancel`,
          { method: 'POST', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      orderService: (encounterId: string, body: import('@clinic/generated-api-types').ClinicalOrderServiceRequest) =>
        request<import('@clinic/generated-api-types').ClinicalCommandResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/services`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      correctResult: (serviceId: string, body: import('@clinic/generated-api-types').ClinicalCorrectResultRequest) =>
        request<import('@clinic/generated-api-types').ClinicalCommandResponse>(
          `/api/v1/clinical/services/${encodeURIComponent(serviceId)}/results/correct`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      finalizeResult: (serviceId: string, body: import('@clinic/generated-api-types').ClinicalFinalizeResultRequest) =>
        request<import('@clinic/generated-api-types').ClinicalCommandResponse>(
          `/api/v1/clinical/services/${encodeURIComponent(serviceId)}/results/finalize`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      complete: (encounterId: string) => request<import('@clinic/generated-api-types').ClinicalEncounterResponse>(
        `/api/v1/encounters/${encodeURIComponent(encounterId)}/complete`, { method: 'POST' },
      ),
      sign: (encounterId: string) => request<import('@clinic/generated-api-types').ClinicalCommandResponse>(
        `/api/v1/encounters/${encodeURIComponent(encounterId)}/sign`, { method: 'POST' },
      ),
      releaseToPatient: (encounterId: string) => request<import('@clinic/generated-api-types').ClinicalEncounterResponse>(
        `/api/v1/encounters/${encodeURIComponent(encounterId)}/release-to-patient`, { method: 'POST' },
      ),
      amend: (encounterId: string, body: import('@clinic/generated-api-types').ClinicalAmendmentRequest) =>
        request<import('@clinic/generated-api-types').ClinicalCommandResponse>(
          `/api/v1/encounters/${encodeURIComponent(encounterId)}/amendments`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
    },
    patientClinicalRecords: {
      list: (patientPublicId: string) => request<import('@clinic/generated-api-types').PatientClinicalRecordListResponse>(
        `/api/v1/patient/clinical-records?${new URLSearchParams({ patientPublicId })}`,
      ),
      get: (patientPublicId: string, encounterId: string) =>
        request<import('@clinic/generated-api-types').PatientClinicalRecordResponse>(
          `/api/v1/patient/clinical-records/${encodeURIComponent(encounterId)}?${new URLSearchParams({ patientPublicId })}`,
        ),
    },
    patients: {
      previewMerge: (sourcePatientId: string,
        body: import('@clinic/generated-api-types').PatientMergePreviewRequest) =>
        request<import('@clinic/generated-api-types').PatientMergePreviewResponse>(
          `/api/v1/admin/patients/${encodeURIComponent(sourcePatientId)}/merge-preview`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      merge: (sourcePatientId: string, body: import('@clinic/generated-api-types').PatientMergeRequest,
        sourceRowVersion: string) =>
        request<import('@clinic/generated-api-types').PatientMergeResultResponse>(
          `/api/v1/admin/patients/${encodeURIComponent(sourcePatientId)}/merge`,
          { method: 'POST', headers: { 'if-match': `"${sourceRowVersion}"` }, body: JSON.stringify(body) },
        ),
      mergeHistory: (targetPatientId: string) =>
        request<import('@clinic/generated-api-types').PatientMergeHistoryResponse>(
          `/api/v1/admin/patients/${encodeURIComponent(targetPatientId)}/merge-history`,
        ),
      myEmergencyContacts: (patientId: string) =>
        request<import('@clinic/generated-api-types').MyEmergencyContactsResponse>(
          `/api/v1/patients/${encodeURIComponent(patientId)}/my-emergency-contacts`,
        ),
      replaceMyEmergencyContacts: (patientId: string,
        body: import('@clinic/generated-api-types').PatientEmergencyContactsRequest, rowVersion: string) =>
        request<import('@clinic/generated-api-types').MyEmergencyContactsResponse>(
          `/api/v1/patients/${encodeURIComponent(patientId)}/my-emergency-contacts`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      references: () => request<import('@clinic/generated-api-types').PatientReferenceResponse>(
        '/api/v1/admin/patients/reference-data',
      ),
      search: (body: import('@clinic/generated-api-types').PatientSearchRequest) =>
        request<import('@clinic/generated-api-types').PatientSummaryListResponse>(
          '/api/v1/admin/patients/search', { method: 'POST', body: JSON.stringify(body) },
        ),
      duplicates: (body: import('@clinic/generated-api-types').PatientDuplicateRequest) =>
        request<import('@clinic/generated-api-types').PatientSummaryListResponse>(
          '/api/v1/admin/patients/duplicates', { method: 'POST', body: JSON.stringify(body) },
        ),
      get: (patientId: string, branchPublicId: string) =>
        request<import('@clinic/generated-api-types').PatientDetailResponse>(
          `/api/v1/admin/patients/${encodeURIComponent(patientId)}?${new URLSearchParams({ branchPublicId })}`,
        ),
      create: (body: import('@clinic/generated-api-types').CreatePatientRequest) =>
        request<import('@clinic/generated-api-types').PatientDetailResponse>(
          '/api/v1/admin/patients', { method: 'POST', body: JSON.stringify(body) },
        ),
      update: (patientId: string, branchPublicId: string,
        body: import('@clinic/generated-api-types').PatientWriteRequest, rowVersion: string) =>
        request<import('@clinic/generated-api-types').PatientDetailResponse>(
          `/api/v1/admin/patients/${encodeURIComponent(patientId)}?${new URLSearchParams({ branchPublicId })}`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      replaceEmergencyContacts: (patientId: string, branchPublicId: string,
        body: import('@clinic/generated-api-types').PatientEmergencyContactsRequest, rowVersion: string) =>
        request<import('@clinic/generated-api-types').PatientDetailResponse>(
          `/api/v1/admin/patients/${encodeURIComponent(patientId)}/emergency-contacts?${new URLSearchParams({ branchPublicId })}`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      clinicalSummary: (patientId: string, branchPublicId: string) =>
        request<import('@clinic/generated-api-types').PatientClinicalSummaryResponse>(
          `/api/v1/patients/${encodeURIComponent(patientId)}/clinical-summary?${new URLSearchParams({ branchPublicId })}`,
        ),
      addAllergy: (patientId: string, branchPublicId: string,
        body: import('@clinic/generated-api-types').PatientAllergyRequest) =>
        request<import('@clinic/generated-api-types').PatientHealthRecordActionResponse>(
          `/api/v1/patients/${encodeURIComponent(patientId)}/allergies?${new URLSearchParams({ branchPublicId })}`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      deactivateAllergy: (patientId: string, branchPublicId: string, allergyId: string, reason: string) =>
        request<import('@clinic/generated-api-types').PatientHealthRecordActionResponse>(
          `/api/v1/patients/${encodeURIComponent(patientId)}/allergies/${encodeURIComponent(allergyId)}/deactivate?${new URLSearchParams({ branchPublicId })}`,
          { method: 'POST', body: JSON.stringify({ reason }) },
        ),
      addCondition: (patientId: string, branchPublicId: string,
        body: import('@clinic/generated-api-types').PatientConditionRequest) =>
        request<import('@clinic/generated-api-types').PatientHealthRecordActionResponse>(
          `/api/v1/patients/${encodeURIComponent(patientId)}/conditions?${new URLSearchParams({ branchPublicId })}`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      resolveCondition: (patientId: string, branchPublicId: string, conditionId: string, reason: string) =>
        request<import('@clinic/generated-api-types').PatientHealthRecordActionResponse>(
          `/api/v1/patients/${encodeURIComponent(patientId)}/conditions/${encodeURIComponent(conditionId)}/resolve?${new URLSearchParams({ branchPublicId })}`,
          { method: 'POST', body: JSON.stringify({ reason }) },
        ),
    },
    catalog: {
      organization: () => request<import('@clinic/generated-api-types').OrganizationCatalogResponse>(
        '/api/v1/admin/catalog/organization',
      ),
      createBranch: (body: import('@clinic/generated-api-types').CreateOrganizationBranchRequest) =>
        request<import('@clinic/generated-api-types').OrganizationBranchResponse>('/api/v1/admin/catalog/branches',
          { method: 'POST', body: JSON.stringify(body) }),
      updateBranch: (branchId: string, body: import('@clinic/generated-api-types').UpdateOrganizationBranchRequest,
        rowVersion: string) => request<import('@clinic/generated-api-types').OrganizationBranchResponse>(
          `/api/v1/admin/catalog/branches/${encodeURIComponent(branchId)}`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) }),
      createSpecialty: (body: import('@clinic/generated-api-types').CreateOrganizationSpecialtyRequest) =>
        request<import('@clinic/generated-api-types').OrganizationSpecialtyResponse>('/api/v1/admin/catalog/specialties',
          { method: 'POST', body: JSON.stringify(body) }),
      updateSpecialty: (specialtyId: string, body: import('@clinic/generated-api-types').UpdateOrganizationSpecialtyRequest,
        rowVersion: string) => request<import('@clinic/generated-api-types').OrganizationSpecialtyResponse>(
          `/api/v1/admin/catalog/specialties/${encodeURIComponent(specialtyId)}`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) }),
      createCategory: (body: import('@clinic/generated-api-types').CreateOrganizationCategoryRequest) =>
        request<import('@clinic/generated-api-types').OrganizationCategoryResponse>('/api/v1/admin/catalog/categories',
          { method: 'POST', body: JSON.stringify(body) }),
      updateCategory: (categoryId: string, body: import('@clinic/generated-api-types').UpdateOrganizationCategoryRequest,
        rowVersion: string) => request<import('@clinic/generated-api-types').OrganizationCategoryResponse>(
          `/api/v1/admin/catalog/categories/${encodeURIComponent(categoryId)}`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) }),
      references: () => request<import('@clinic/generated-api-types').CatalogReferenceResponse>(
        '/api/v1/admin/catalog/reference-data',
      ),
      rooms: (branchPublicId: string) => request<import('@clinic/generated-api-types').CatalogRoomListResponse>(
        `/api/v1/admin/catalog/rooms?${new URLSearchParams({ branchPublicId }).toString()}`,
      ),
      createRoom: (body: import('@clinic/generated-api-types').CreateCatalogRoomRequest) =>
        request<import('@clinic/generated-api-types').CatalogRoomResponse>('/api/v1/admin/catalog/rooms', {
          method: 'POST', body: JSON.stringify(body),
        }),
      updateRoom: (roomId: string, body: import('@clinic/generated-api-types').UpdateCatalogRoomRequest,
        rowVersion: string) => request<import('@clinic/generated-api-types').CatalogRoomResponse>(
          `/api/v1/admin/catalog/rooms/${encodeURIComponent(roomId)}`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      services: (branchPublicId: string) => request<import('@clinic/generated-api-types').CatalogServiceListResponse>(
        `/api/v1/admin/catalog/services?${new URLSearchParams({ branchPublicId }).toString()}`,
      ),
      createService: (branchPublicId: string, body: import('@clinic/generated-api-types').CreateCatalogServiceRequest) =>
        request<import('@clinic/generated-api-types').CatalogServiceResponse>(
          `/api/v1/admin/catalog/services?${new URLSearchParams({ branchPublicId }).toString()}`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      updateService: (serviceId: string, branchPublicId: string,
        body: import('@clinic/generated-api-types').UpdateCatalogServiceRequest, rowVersion: string) =>
        request<import('@clinic/generated-api-types').CatalogServiceResponse>(
          `/api/v1/admin/catalog/services/${encodeURIComponent(serviceId)}?${new URLSearchParams({ branchPublicId }).toString()}`,
          { method: 'PUT', headers: { 'if-match': `"${rowVersion}"` }, body: JSON.stringify(body) },
        ),
      setDefaultRoom: (serviceId: string, body: { branchPublicId: string; roomPublicId: string | null }) =>
        request<import('@clinic/generated-api-types').CatalogServiceResponse>(
          `/api/v1/admin/catalog/services/${encodeURIComponent(serviceId)}/default-room`,
          { method: 'PUT', body: JSON.stringify(body) },
        ),
      setBranchPrice: (serviceId: string, body: import('@clinic/generated-api-types').SetCatalogBranchPriceRequest) =>
        request<import('@clinic/generated-api-types').CatalogServiceResponse>(
          `/api/v1/admin/catalog/services/${encodeURIComponent(serviceId)}/prices`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
    },
    staff: {
      references: () =>
        request<import('@clinic/generated-api-types').StaffReferenceResponse>(
          '/api/v1/admin/staff/reference-data',
        ),
      list: (query: {
        query?: string;
        branchPublicId?: string;
        employeeType?: import('@clinic/generated-api-types').EmployeeType;
        accountStatus?: import('@clinic/generated-api-types').AccountStatus;
        page?: number;
        pageSize?: number;
      } = {}) => {
        const search = new URLSearchParams();
        Object.entries(query).forEach(([key, value]) => {
          if (value !== undefined && value !== '') search.set(key, String(value));
        });
        const suffix = search.size ? `?${search.toString()}` : '';
        return request<import('@clinic/generated-api-types').StaffListResponse>(
          `/api/v1/admin/staff${suffix}`,
        );
      },
      get: (staffId: string) =>
        request<import('@clinic/generated-api-types').StaffResponse>(
          `/api/v1/admin/staff/${encodeURIComponent(staffId)}`,
        ),
      create: (body: import('@clinic/generated-api-types').CreateStaffRequestWritable) =>
        request<import('@clinic/generated-api-types').StaffResponse>('/api/v1/admin/staff', {
          method: 'POST',
          body: JSON.stringify(body),
        }),
      update: (
        staffId: string,
        body: import('@clinic/generated-api-types').UpdateStaffRequest,
        employeeRowVersion: string,
        doctorRowVersion?: string,
      ) =>
        request<import('@clinic/generated-api-types').StaffResponse>(
          `/api/v1/admin/staff/${encodeURIComponent(staffId)}`,
          {
            method: 'PUT',
            headers: { 'if-match': `"${employeeRowVersion}${doctorRowVersion ? `:${doctorRowVersion}` : ''}"` },
            body: JSON.stringify(body),
          },
        ),
      setStatus: (userId: string, body: import('@clinic/generated-api-types').SetAccountStatusRequest) =>
        request<import('@clinic/generated-api-types').StaffResponse>(
          `/api/v1/admin/users/${encodeURIComponent(userId)}/status`,
          { method: 'PUT', body: JSON.stringify(body) },
        ),
      unlock: (userId: string, body: import('@clinic/generated-api-types').ReasonRequest) =>
        request<import('@clinic/generated-api-types').StaffResponse>(
          `/api/v1/admin/users/${encodeURIComponent(userId)}/unlock`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      grantRole: (userId: string, body: import('@clinic/generated-api-types').GrantRoleRequest) =>
        request<import('@clinic/generated-api-types').StaffResponse>(
          `/api/v1/admin/users/${encodeURIComponent(userId)}/roles`,
          { method: 'POST', body: JSON.stringify(body) },
        ),
      revokeRole: (userId: string, assignmentId: string, body: import('@clinic/generated-api-types').ReasonRequest) =>
        request<import('@clinic/generated-api-types').StaffResponse>(
          `/api/v1/admin/users/${encodeURIComponent(userId)}/roles/${encodeURIComponent(assignmentId)}`,
          { method: 'DELETE', body: JSON.stringify(body) },
        ),
    },
    health: {
      live: () => request<import('@clinic/generated-api-types').HealthResponse>('/health/live'),
      ready: () => request<import('@clinic/generated-api-types').ReadinessResponse>('/health/ready'),
    },
  };
}

export class ApiNetworkError extends Error {
  constructor(cause: unknown) {
    super('Không nhận được phản hồi từ máy chủ. Kiểm tra kết nối mạng.', { cause });
    this.name = 'ApiNetworkError';
  }
}

export class ApiClientError extends Error {
  readonly status: number;
  readonly code: string;
  readonly requestId?: string;

  constructor(
    status: number,
    code: string,
    message: string,
    requestId?: string,
  ) {
    super(message);
    this.status = status;
    this.code = code;
    this.requestId = requestId;
  }
}
