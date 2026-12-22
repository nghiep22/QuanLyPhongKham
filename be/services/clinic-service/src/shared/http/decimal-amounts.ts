import { z } from 'zod';

// Formatting checks the decimal scale while leaving the submitted number intact.
export const money = z.number().min(0).max(999_999_999_999)
  .refine((value) => Number(value.toFixed(2)) === value, 'Số tiền có tối đa 2 chữ số thập phân.');

export const quantity = z.number().positive().max(999_999_999)
  .refine((value) => Number(value.toFixed(3)) === value, 'Số lượng có tối đa 3 chữ số thập phân.');
