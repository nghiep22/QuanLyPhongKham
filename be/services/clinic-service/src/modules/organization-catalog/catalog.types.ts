import type { ClinicPrincipal } from '../identity/index.js';

export const roomTypes = ['CONSULTATION', 'PROCEDURE', 'LAB', 'IMAGING', 'PHARMACY', 'OTHER'] as const;
export const serviceTypes = ['CONSULTATION', 'LAB', 'IMAGING', 'PROCEDURE', 'VACCINATION', 'OTHER'] as const;
export type RoomType = typeof roomTypes[number];
export type ServiceType = typeof serviceTypes[number];

export type ClinicalResultFieldSchema = {
  type: 'string' | 'number' | 'integer' | 'boolean';
  title: string;
  unit?: string;
  minLength?: number;
  maxLength?: number;
  minimum?: number;
  maximum?: number;
  enum?: string[];
};
export type ClinicalResultSchema = {
  type: 'object';
  additionalProperties: false;
  required: string[];
  properties: Record<string, ClinicalResultFieldSchema>;
};

export type BranchReference = { id: number; publicId: string; code: string; name: string };
export type CategoryReference = { id: number; publicId: string; code: string; name: string };
export type SpecialtyReference = { id: number; publicId: string; code: string; name: string };

export type PublicBranch = Omit<BranchReference, 'id'> & {
  phone: string | null;
  email: string | null;
  addressLine: string;
  ward: string | null;
  district: string | null;
  province: string | null;
  timezoneName: string;
  bookingHorizonDays: number;
  onlineHoldMinutes: number;
  cancellationDeadlineMinutes: number;
};

export type PublicSpecialty = Omit<SpecialtyReference, 'id'> & { description: string | null };

export type OrganizationBranch = PublicBranch & {
  id: number; medicalLicenseNo: string | null; checkInEarlyMinutes: number;
  checkInLateMinutes: number; walkInMaxWaitMinutes: number; isActive: boolean; rowVersion: string;
};
export type OrganizationSpecialty = SpecialtyReference & {
  description: string | null; isActive: boolean; rowVersion: string;
};
export type OrganizationCategory = CategoryReference & {
  displayOrder: number; isActive: boolean; rowVersion: string;
};
export type BranchFields = Omit<OrganizationBranch, 'id' | 'publicId' | 'code' | 'rowVersion'>;
export type CreateBranchInput = BranchFields & { code: string };
export type UpdateBranchInput = BranchFields;
export type CreateSpecialtyInput = { code: string; name: string; description: string | null };
export type UpdateSpecialtyInput = Omit<CreateSpecialtyInput, 'code'> & { isActive: boolean };
export type CreateCategoryInput = { code: string; name: string; displayOrder: number };
export type UpdateCategoryInput = Omit<CreateCategoryInput, 'code'> & { isActive: boolean };

export type PublicService = {
  publicId: string;
  code: string;
  name: string;
  type: ServiceType;
  category: Omit<CategoryReference, 'id'>;
  specialty: Omit<SpecialtyReference, 'id'> | null;
  durationMinutes: number;
  requiresDoctor: boolean;
  price: { amount: string; currency: 'VND'; effectiveFrom: string };
};

export type PublicDoctor = {
  publicId: string;
  portraitVersion?: string | null;
  fullName: string;
  academicTitle: string | null;
  biography: string | null;
  defaultSlotMinutes: number;
  branches: Array<{ publicId: string; name: string }>;
  specialties: Array<{ publicId: string; name: string }>;
  servicePublicIds: string[];
};

export type Room = {
  id: number;
  publicId: string;
  branchId: number;
  branch: Omit<BranchReference, 'id'>;
  code: string;
  name: string;
  type: RoomType;
  floorNo: number | null;
  locationDescription?: string | null;
  location?: string | null;
  capacity: number;
  isActive: boolean;
  rowVersion: string;
};

export type BranchPrice = {
  publicId: string;
  amount: string;
  currency: 'VND';
  effectiveFrom: string;
  effectiveTo: string | null;
  isAvailable: boolean;
};

export type ServiceRoom = { publicId: string; name: string; location: string | null; isActive?: boolean };
export type CatalogService = {
  defaultRoom?: ServiceRoom | null;
  id: number;
  publicId: string;
  code: string;
  name: string;
  type: ServiceType;
  category: CategoryReference;
  specialty: SpecialtyReference | null;
  durationMinutes: number;
  basePrice: string;
  requiresDoctor: boolean;
  resultSchema: ClinicalResultSchema | null;
  isActive: boolean;
  branchPrices: BranchPrice[];
  rowVersion: string;
};

export type CreateRoomInput = {
  branchPublicId: string;
  code: string;
  name: string;
  type: RoomType;
  floorNo?: number;
  locationDescription?: string | null;
  capacity: number;
};
export type UpdateRoomInput = Omit<CreateRoomInput, 'branchPublicId' | 'code'> & { isActive: boolean };

export type CreateServiceInput = {
  categoryPublicId: string;
  specialtyPublicId?: string;
  code: string;
  name: string;
  type: ServiceType;
  durationMinutes: number;
  basePrice: string;
  requiresDoctor: boolean;
  resultSchema?: ClinicalResultSchema | null;
};
export type UpdateServiceInput = Omit<CreateServiceInput, 'code'> & { isActive: boolean };
export type SetBranchPriceInput = {
  branchPublicId: string;
  amount: string;
  effectiveFrom: string;
  isAvailable: boolean;
};

export interface CatalogRepository {
  setDefaultRoom(actor: ClinicPrincipal, branchId: number, serviceId: number, roomPublicId: string | null, requestId: string): Promise<void>;
  listOrganizationBranches(): Promise<OrganizationBranch[]>;
  listOrganizationSpecialties(): Promise<OrganizationSpecialty[]>;
  listOrganizationCategories(): Promise<OrganizationCategory[]>;
  createBranch(actor: ClinicPrincipal, input: CreateBranchInput, requestId: string): Promise<string>;
  updateBranch(actor: ClinicPrincipal, branchId: number, input: UpdateBranchInput, expectedVersion: string, requestId: string): Promise<void>;
  createSpecialty(actor: ClinicPrincipal, input: CreateSpecialtyInput, requestId: string): Promise<string>;
  updateSpecialty(actor: ClinicPrincipal, specialtyId: number, input: UpdateSpecialtyInput, expectedVersion: string, requestId: string): Promise<void>;
  createCategory(actor: ClinicPrincipal, input: CreateCategoryInput, requestId: string): Promise<string>;
  updateCategory(actor: ClinicPrincipal, categoryId: number, input: UpdateCategoryInput, expectedVersion: string, requestId: string): Promise<void>;
  listPublicBranches(): Promise<PublicBranch[]>;
  listPublicSpecialties(): Promise<PublicSpecialty[]>;
  listPublicServices(branchPublicId: string, specialtyPublicId?: string, query?: string): Promise<PublicService[]>;
  listPublicDoctors(branchPublicId?: string, specialtyPublicId?: string, servicePublicId?: string, query?: string): Promise<PublicDoctor[]>;
  getPublicDoctorPortrait(publicId: string): Promise<Buffer | null>;
  hasPermission(actorUserId: number, branchId: number | null): Promise<boolean>;
  listManageableBranches(actorUserId: number): Promise<BranchReference[]>;
  listCategories(): Promise<CategoryReference[]>;
  listSpecialties(): Promise<SpecialtyReference[]>;
  resolveBranch(publicId: string): Promise<BranchReference | null>;
  resolveCategory(publicId: string): Promise<CategoryReference | null>;
  resolveSpecialty(publicId: string): Promise<SpecialtyReference | null>;
  listRooms(branchId: number): Promise<Room[]>;
  getRoom(publicId: string): Promise<Room | null>;
  createRoom(actor: ClinicPrincipal, branchId: number, input: CreateRoomInput, requestId: string): Promise<string>;
  updateRoom(actor: ClinicPrincipal, room: Room, input: UpdateRoomInput, expectedVersion: string, requestId: string): Promise<void>;
  listServices(branchId: number): Promise<CatalogService[]>;
  getService(publicId: string, branchId: number): Promise<CatalogService | null>;
  createService(actor: ClinicPrincipal, categoryId: number, specialtyId: number | null, input: CreateServiceInput, requestId: string): Promise<string>;
  updateService(actor: ClinicPrincipal, serviceId: number, categoryId: number, specialtyId: number | null, input: UpdateServiceInput, expectedVersion: string, requestId: string): Promise<void>;
  setBranchPrice(actor: ClinicPrincipal, branchId: number, serviceId: number, input: SetBranchPriceInput, requestId: string): Promise<void>;
}
