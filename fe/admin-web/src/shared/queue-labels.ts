export function receptionDeskName(displayNumber: string): string {
  if (displayNumber.startsWith('H')) return 'Quầy có lịch hẹn'
  if (displayNumber.startsWith('D')) return 'Quầy trực tiếp'
  return 'Quầy đăng ký'
}
