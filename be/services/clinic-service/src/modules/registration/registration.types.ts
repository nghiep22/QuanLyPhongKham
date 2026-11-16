export type Arrival = {
  publicId: string;
  displayNumber: string;
  arrivalChannel: 'DIRECT' | 'ONLINE';
  callCount: number;
  displayName: string;
  identityLast4: string | null;
  status: 'WAITING' | 'CALLED' | 'REGISTERED';
  arrivedAtUtc: string;
  calledAtUtc: string | null;
  registeredAtUtc: string | null;
  appointmentPublicId: string | null;
  appointmentCode: string | null;
  patientPublicId: string | null;
  encounterPublicId: string | null;
  scheduledStartUtc: string | null;
  doctorName: string | null;
  roomName: string | null;
  paymentNumber: string | null;
  paymentAmount: string | null;
};

export type IssueArrivalInput = {
  branchPublicId: string;
  appointmentPublicId?: string | null;
  displayName?: string | null;
  identityLast4?: string | null;
};

export type RegisterArrivalInput = {
  patientPublicId: string;
  doctorPublicId?: string | null;
  roomPublicId?: string | null;
  servicePublicId?: string | null;
  chiefComplaint?: string | null;
  priorityLevel: number;
  paymentMethod: 'CASH' | 'CARD' | 'BANK_TRANSFER' | 'EWALLET' | 'OTHER';
  externalTransactionId?: string | null;
};

export type ArrivalReceipt = { publicId: string; displayNumber: string };
export type ArrivalChannel = Arrival['arrivalChannel'];
export type ServicePrepaymentOrder = {
  publicId: string; encounterPublicId: string; encounterCode: string;
  patientName: string; patientCode: string; serviceName: string; serviceCode: string;
  amount: string; status: 'ORDERED' | 'IN_PROGRESS'; displayNumber: string | null;
  doctorName: string; paymentNumber: string | null; paidAtUtc: string | null;
};
export type RegistrationReceipt = {
  encounterPublicId: string;
  queueTicketPublicId: string;
  paymentPublicId: string | null;
  displayNumber: string;
  paymentAmount: string;
};
