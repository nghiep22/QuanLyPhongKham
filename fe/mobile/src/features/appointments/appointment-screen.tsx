import { ApiClientError } from '@clinic/generated-api-client';
import type { Appointment, AvailabilitySlot, PatientAccessLink, PublicBranch, PublicService } from '@clinic/generated-api-types';
import { appointmentStatusLabels, BookingAttemptError, canChangeAppointment, findBookedAppointment, isUpcomingAppointment,
  patientAppointmentStatus, type BookingAttempt, type BookingRequest } from '@clinic/patient-appointments';
import { useFocusEffect } from '@react-navigation/native';
import { useQueryClient } from '@tanstack/react-query';
import { useCallback, useEffect, useRef, useState } from 'react';
import { ActivityIndicator, Alert, Pressable, RefreshControl, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { apiClient } from '../../shared/api/client';
import type { BookingIntent } from '../discovery/discovery-screens';
import { bookingAttempts, sendBooking } from './booking-attempts';
import { useAppointmentClock } from './use-appointment-clock';

const changeUnavailable = 'Lịch không còn tự đổi hoặc hủy được. Hãy tải lại danh sách hoặc liên hệ phòng khám.';
type ServiceCatalog = { branchId: string; services: PublicService[] };

function localDate(offset = 0) {
  const value = new Date(); value.setDate(value.getDate() + offset);
  return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, '0')}-${String(value.getDate()).padStart(2, '0')}`;
}
function validDate(value: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00.000Z`);
  return !Number.isNaN(parsed.valueOf()) && parsed.toISOString().slice(0, 10) === value;
}
function message(error: unknown) {
  if (error instanceof BookingAttemptError) return error.message;
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống. Vui lòng thử lại.';
  const messages: Record<string, string> = {
    SLOT_CONFLICT: 'Khung giờ vừa được người khác giữ. Hãy chọn giờ khác.',
    BOOKING_POLICY_CONFLICT: 'Đã ngoài thời hạn cho phép đặt, đổi hoặc hủy lịch. Hãy liên hệ phòng khám.',
    AVAILABILITY_CHANGED: 'Bác sĩ hoặc dịch vụ không còn nhận lịch này.',
    IDEMPOTENCY_KEY_REUSED: 'Nội dung yêu cầu đã thay đổi. Vui lòng thử lại.',
    APPOINTMENT_STATE_CONFLICT: 'Trạng thái lịch hẹn vừa thay đổi. Hãy tải lại.',
    FORBIDDEN: 'Bạn không còn quyền đặt lịch cho hồ sơ này.',
  };
  return messages[error.code] ?? error.message;
}
function money(value: string) { return `${Number(value).toLocaleString('vi-VN')} ₫`; }

export function AppointmentScreen({ userId, bookingIntent, onBookingIntentHandled }: {
  userId: string;
  bookingIntent?: BookingIntent;
  onBookingIntentHandled?: () => void;
}) {
  const queryClient = useQueryClient();
  const now = useAppointmentClock();
  const [profiles, setProfiles] = useState<PatientAccessLink[]>([]);
  const [branches, setBranches] = useState<PublicBranch[]>([]);
  const [serviceCatalog, setServiceCatalog] = useState<ServiceCatalog | null>(null);
  const [slots, setSlots] = useState<AvailabilitySlot[]>([]);
  const [slotsFor, setSlotsFor] = useState('');
  const [appointments, setAppointments] = useState<Appointment[]>([]);
  const [appointmentView, setAppointmentView] = useState<'upcoming' | 'history'>('upcoming');
  const [profileId, setProfileId] = useState('');
  const [branchId, setBranchId] = useState(bookingIntent?.branchPublicId ?? '');
  const [serviceId, setServiceId] = useState(bookingIntent?.servicePublicId ?? '');
  const [doctorFilter, setDoctorFilter] = useState(bookingIntent?.doctorPublicId ? {
    publicId: bookingIntent.doctorPublicId, name: bookingIntent.doctorName ?? 'bác sĩ đã chọn',
  } : null);
  const [date, setDate] = useState(localDate(1));
  const [complaint, setComplaint] = useState(''); const [rescheduling, setRescheduling] = useState<Appointment | null>(null);
  const [loading, setLoading] = useState(true); const [searching, setSearching] = useState(false);
  const [servicesLoading, setServicesLoading] = useState(false); const [serviceReload, setServiceReload] = useState(0);
  const [submittingSlotId, setSubmittingSlotId] = useState<string | null>(null);
  const [refreshing, setRefreshing] = useState(false);
  const [error, setError] = useState<string | null>(null); const [notice, setNotice] = useState<string | null>(null);
  const [bookingError, setBookingError] = useState<string | null>(null);
  const [bookingErrorSlotId, setBookingErrorSlotId] = useState<string | null>(null);
  const [serviceError, setServiceError] = useState<string | null>(null);
  const [pending, setPending] = useState<BookingAttempt | null>(null);
  const [attemptError, setAttemptError] = useState<string | null>(null);
  const [reconciled, setReconciled] = useState(false);
  const [attemptBusy, setAttemptBusy] = useState(false);
  const attemptScope = `patient-${userId}`;
  const page = useRef<ScrollView>(null);
  const bookingInFlight = useRef(false);
  const loadRequest = useRef(0);
  const slotRequest = useRef(0);
  const services = serviceCatalog?.branchId === branchId ? serviceCatalog.services : [];
  const selectedService = services.find((item) => item.publicId === serviceId);
  const hasBranch = branches.some((branch) => branch.publicId === branchId);
  const canSearchSlots = Boolean(selectedService && hasBranch) && (!rescheduling || rescheduling.branch.publicId === branchId);
  const bookingDoctor = selectedService?.type === 'CONSULTATION' ? doctorFilter : null;
  const slotFilter = JSON.stringify([branchId, serviceId, date, bookingDoctor?.publicId ?? '']);
  const slotFilterRef = useRef(slotFilter);
  slotFilterRef.current = slotFilter;
  const visibleSlots = slotsFor === slotFilter ? slots : [];
  const canChange = (item: Appointment, timestamp: number) => canChangeAppointment(item,
    branches.find((branch) => branch.publicId === item.branch.publicId)?.cancellationDeadlineMinutes, timestamp);
  const reschedulingAppointment = appointments.find((item) => item.publicId === rescheduling?.publicId);
  const visibleAppointments = appointments.map((item) => ({ item, status: patientAppointmentStatus(item, now) }))
    .filter(({ status }) => isUpcomingAppointment(status) === (appointmentView === 'upcoming'))
    .sort((left, right) => (appointmentView === 'upcoming' ? 1 : -1)
      * (Date.parse(left.item.scheduledStartUtc) - Date.parse(right.item.scheduledStartUtc)));

  useEffect(() => { setBookingError(null); setBookingErrorSlotId(null); }, [slotFilter]);

  const readAttempt = useCallback(() => bookingAttempts.load(attemptScope).catch(() => null), [attemptScope]);
  const load = useCallback(async (refresh = false) => {
    const requestNumber = ++loadRequest.current;
    if (refresh) setRefreshing(true);
    else setLoading(true);
    setError(null);
    try {
      if (!bookingInFlight.current) setPending(await readAttempt());
      const [access, branchResponse, appointmentResponse] = await Promise.all([
        apiClient.patientAccess.get(), apiClient.publicCatalog.branches(), apiClient.appointments.list(),
      ]);
      if (requestNumber !== loadRequest.current) return false;
      const attempt = bookingInFlight.current ? null : await readAttempt();
      const booked = attempt && findBookedAppointment(attempt.request, appointmentResponse.data);
      if (booked) {
        await bookingAttempts.clear(attemptScope);
        setPending(null); setReconciled(false); setAttemptError(null); setRescheduling(null); setSlots([]); setSlotsFor('');
        setNotice(`Yêu cầu trước đã thành công: lịch ${booked.code}, ${booked.serviceDateLocal} lúc ${booked.startTimeLocal}.`);
      }
      const allowed = access.data.links.filter((item) => item.bookingAllowed);
      setProfiles(allowed); setBranches(branchResponse.data); setAppointments(appointmentResponse.data);
      setProfileId((current) => allowed.some((item) => item.patient.publicId === current)
        ? current : allowed[0]?.patient.publicId || '');
      setBranchId((current) => current || branchResponse.data[0]?.publicId || '');
      return true;
    } catch (cause) { if (requestNumber === loadRequest.current) setError(message(cause)); return false; }
    finally { if (requestNumber === loadRequest.current) { setLoading(false); setRefreshing(false); } }
  }, [attemptScope, readAttempt]);
  useFocusEffect(useCallback(() => {
    void load();
    return () => { loadRequest.current++; };
  }, [load]));

  useEffect(() => {
    if (!bookingIntent) return;
    setRescheduling(null);
    if (bookingIntent.branchPublicId) setBranchId(bookingIntent.branchPublicId);
    if (bookingIntent.servicePublicId) setServiceId(bookingIntent.servicePublicId);
    setDoctorFilter(bookingIntent.doctorPublicId ? {
      publicId: bookingIntent.doctorPublicId,
      name: bookingIntent.doctorName ?? 'bác sĩ đã chọn',
    } : null);
    slotRequest.current++; setSearching(false); setSlots([]); setSlotsFor('');
    onBookingIntentHandled?.();
  }, [bookingIntent, onBookingIntentHandled]);

  useEffect(() => {
    if (!branchId) {
      setServiceCatalog(null); setServiceId(''); setServiceError(null); setServicesLoading(false);
      return;
    }
    let active = true;
    slotRequest.current++; setSearching(false); setServiceCatalog(null); setSlots([]); setSlotsFor('');
    setServiceError(null); setServicesLoading(true);
    void apiClient.publicCatalog.services({ branchPublicId: branchId }).then((response) => {
      if (!active) return;
      setServiceCatalog({ branchId, services: response.data });
      setServiceId((current) => current || response.data[0]?.publicId || '');
    }).catch((cause) => {
      if (!active) return;
      setServiceError(message(cause));
    }).finally(() => { if (active) setServicesLoading(false); });
    return () => { active = false; };
  }, [branchId, serviceReload]);

  const findSlots = async () => {
    if (!canSearchSlots || !validDate(date)) {
      setBookingErrorSlotId(null);
      setBookingError('Chọn chi nhánh, dịch vụ và nhập ngày hợp lệ theo YYYY-MM-DD.'); return;
    }
    if (rescheduling && (!reschedulingAppointment || !canChange(reschedulingAppointment, Date.now()))) {
      setBookingErrorSlotId(null);
      setBookingError(changeUnavailable); return;
    }
    const requestNumber = ++slotRequest.current;
    const requestedFilter = slotFilter;
    setSearching(true); setSlots([]); setSlotsFor(''); setBookingError(null); setBookingErrorSlotId(null); setNotice(null);
    try {
      const response = await apiClient.publicCatalog.availability({ branchPublicId: branchId, servicePublicId: serviceId,
        ...(bookingDoctor ? { doctorPublicId: bookingDoctor.publicId } : {}), fromDate: date, toDate: date });
      if (requestNumber === slotRequest.current && requestedFilter === slotFilterRef.current) {
        setSlots(response.data); setSlotsFor(requestedFilter);
      }
    } catch (cause) { if (requestNumber === slotRequest.current) setBookingError(message(cause)); }
    finally { if (requestNumber === slotRequest.current) setSearching(false); }
  };

  const chooseSlot = async (slot: AvailabilitySlot) => {
    if (bookingInFlight.current || pending) return;
    setBookingErrorSlotId(slot.publicId);
    if (!canSearchSlots || slotsFor !== slotFilter || !visibleSlots.some((item) => item.publicId === slot.publicId)
      || slot.serviceDateLocal !== date || slot.branch.publicId !== branchId
      || slot.service.publicId !== serviceId || (bookingDoctor && slot.doctor.publicId !== bookingDoctor.publicId)) {
      setBookingErrorSlotId(null);
      setBookingError('Khung giờ không còn khớp lựa chọn hiện tại. Hãy tìm lại.'); return;
    }
    if (!rescheduling && !profiles.some((item) => item.patient.publicId === profileId)) {
      setBookingError('Hồ sơ không còn quyền đặt lịch. Hãy tải lại danh sách hồ sơ.'); return;
    }
    if (!profileId && !rescheduling) { setBookingError('Chọn hồ sơ bệnh nhân trước khi đặt lịch.'); return; }
    if (rescheduling && (!reschedulingAppointment || !canChange(reschedulingAppointment, Date.now()))) {
      setBookingError(changeUnavailable); return;
    }
    const request: BookingRequest = rescheduling
      ? { type: 'reschedule', appointmentPublicId: rescheduling.publicId, body: { newSlotPublicId: slot.publicId,
        newServicePublicId: serviceId, reason: 'Bệnh nhân chủ động đổi lịch trên ứng dụng' } }
      : { type: 'book', body: { patientPublicId: profileId, slotPublicId: slot.publicId, servicePublicId: serviceId,
        ...(complaint.trim() ? { chiefComplaint: complaint.trim() } : {}) } };
    const subject = rescheduling ? `Đổi lịch ${rescheduling.code} sang`
      : `Đặt lịch cho ${profiles.find((item) => item.patient.publicId === profileId)?.patient.fullName},`;
    setSubmittingSlotId(slot.publicId);
    await submitBooking({ request, summary: `${subject} ${slot.serviceDateLocal} lúc ${slot.startTimeLocal} · ${slot.service.name}` });
  };

  const submitBooking = async (draft: Omit<BookingAttempt, 'key'> & { key?: string }) => {
    if (bookingInFlight.current) return;
    bookingInFlight.current = true; setAttemptBusy(true); setAttemptError(null); setReconciled(false);
    setBookingError(null); setNotice(null);
    try {
      const response = await bookingAttempts.submit(attemptScope, draft, sendBooking);
      bookingInFlight.current = false;
      setPending(null); setSlots([]); setSlotsFor(''); setComplaint(''); setRescheduling(null);
      setNotice(draft.request.type === 'reschedule' ? `Đã chuyển lịch ${response.data.code} sang khung giờ mới.`
        : `Đã giữ chỗ ${response.data.code}. Phòng khám sẽ xác nhận trước khi hết hạn.`);
      await queryClient.invalidateQueries({ queryKey: ['mobile', 'appointments'] });
      await load(true);
    } catch (cause) {
      const unresolved = await readAttempt();
      setPending(unresolved);
      if (unresolved) { setAttemptError(message(cause)); page.current?.scrollTo({ y: 0 }); }
      else setBookingError(message(cause));
    } finally { bookingInFlight.current = false; setSubmittingSlotId(null); setAttemptBusy(false); }
  };

  const reconcile = async () => {
    setAttemptBusy(true); setAttemptError(null); setReconciled(false);
    if (await load(true) && await readAttempt()) setReconciled(true);
    setAttemptBusy(false);
  };

  const discardAttempt = () => Alert.alert('Bỏ yêu cầu này?', 'Bạn sẽ chọn lại lịch từ đầu.', [
    { text: 'Giữ lại', style: 'cancel' },
    { text: 'Bỏ yêu cầu', style: 'destructive', onPress: () => {
      void bookingAttempts.clear(attemptScope).then(() => {
        setPending(null); setReconciled(false); setAttemptError(null); setSlots([]); setSlotsFor('');
      }).catch((cause) => setAttemptError(message(cause)));
    } },
  ]);

  const startReschedule = (item: Appointment) => {
    if (!canChange(item, Date.now())) { setError(changeUnavailable); return; }
    setError(null);
    setRescheduling(item); setBranchId(item.branch.publicId); setServiceId(item.service.publicId); setDoctorFilter(null);
    slotRequest.current++; setSearching(false); setSlots([]); setSlotsFor('');
    setDate(item.serviceDateLocal);
  };

  const submitCancellation = async (item: Appointment) => {
    if (!canChange(item, Date.now())) { setError(changeUnavailable); return; }
    setError(null);
    try {
      await apiClient.appointments.cancel(item.publicId, { reason: 'Bệnh nhân chủ động hủy trên ứng dụng' });
      await queryClient.invalidateQueries({ queryKey: ['mobile', 'appointments'] });
      await load(true);
    } catch (cause) { setError(message(cause)); }
  };

  const cancel = (item: Appointment) => {
    if (!canChange(item, Date.now())) { setError(changeUnavailable); return; }
    Alert.alert('Hủy lịch hẹn', `${item.code} · ${item.service.name}`, [
      { text: 'Giữ lịch', style: 'cancel' },
      { text: 'Hủy lịch', style: 'destructive', onPress: () => void submitCancellation(item) },
    ]);
  };

  if (loading) return <SafeAreaView style={styles.center}><ActivityIndicator color="#167665" size="large" />
    <Text style={styles.muted}>Đang tải lịch khám…</Text></SafeAreaView>;

  return <SafeAreaView style={styles.screen}><ScrollView ref={page} contentContainerStyle={styles.page} keyboardShouldPersistTaps="handled"
    refreshControl={<RefreshControl refreshing={refreshing} onRefresh={() => void load(true)} />}>
    <Text style={styles.eyebrow}>ĐẶT LỊCH TRỰC TUYẾN</Text><Text style={styles.heading}>Chọn khung giờ phù hợp</Text>
    <Text style={styles.muted}>Giờ khám theo chi nhánh. Khi đến, trình CCCD tại lễ tân để nhận số thứ tự; mã lịch hẹn không phải số chờ khám.</Text>
    {error && <Text accessibilityRole="alert" style={styles.error}>{error}</Text>}
    {pending && <View style={styles.attempt}>
      <Text accessibilityRole="header" style={styles.cardTitle}>Chưa rõ kết quả yêu cầu trước</Text>
      <Text accessibilityRole="alert" style={styles.date}>{pending.summary}</Text>
      <Text style={styles.muted}>Lịch có thể đã được ghi nhận dù bạn chưa nhận được phản hồi. Gửi lại sẽ không tạo lịch trùng.</Text>
      {attemptError && <Text accessibilityRole="alert" style={styles.error}>{attemptError}</Text>}
      {reconciled && <Text accessibilityRole="alert" style={styles.warning}>
        Danh sách lịch vừa tải chưa có lịch này. Bạn có thể gửi lại, hoặc bỏ yêu cầu để chọn lịch khác.</Text>}
      <Pressable accessibilityRole="button" disabled={attemptBusy} style={[styles.button, attemptBusy && styles.disabled]}
        onPress={() => void submitBooking(pending)}>
        {attemptBusy ? <ActivityIndicator color="white" /> : <Text style={styles.buttonText}>Gửi lại yêu cầu này</Text>}</Pressable>
      <View style={styles.actions}>
        <Pressable accessibilityRole="button" disabled={attemptBusy} style={[styles.secondary, attemptBusy && styles.disabled]}
          onPress={() => void reconcile()}><Text style={styles.secondaryText}>Tải lịch để đối chiếu</Text></Pressable>
        {reconciled && <Pressable accessibilityRole="button" disabled={attemptBusy} style={[styles.danger, attemptBusy && styles.disabled]}
          onPress={discardAttempt}><Text style={styles.dangerText}>Bỏ yêu cầu này</Text></Pressable>}
      </View></View>}
    {rescheduling && <View style={styles.banner}><Text style={styles.cardTitle}>Đang đổi lịch {rescheduling.code}</Text>
      <Pressable onPress={() => { slotRequest.current++; setSearching(false); setRescheduling(null);
        setSlots([]); setSlotsFor(''); }}><Text style={styles.link}>Thoát</Text></Pressable></View>}
    {bookingDoctor && !rescheduling && <View style={styles.banner}><Text style={styles.cardTitle}>Ưu tiên lịch của {bookingDoctor.name}</Text>
      <Pressable onPress={() => { slotRequest.current++; setSearching(false); setDoctorFilter(null);
        setSlots([]); setSlotsFor(''); }}><Text style={styles.link}>Bỏ lọc</Text></Pressable></View>}

    {!rescheduling && <><Text style={styles.label}>Hồ sơ đi khám</Text><View style={styles.wrap}>{profiles.map((item) =>
      <Chip key={item.patient.publicId} label={`${item.patient.fullName} · ${item.patient.code}`}
        active={profileId === item.patient.publicId} onPress={() => setProfileId(item.patient.publicId)} />)}</View>
      {!profiles.length && <Text style={styles.empty}>Chưa có hồ sơ được phép đặt lịch.</Text>}</>}
    <Text style={styles.label}>Chi nhánh</Text>
    {rescheduling ? <Text style={styles.muted}>{rescheduling.branch.name}</Text>
      : <View style={styles.wrap}>{branches.map((item) =>
        <Chip key={item.publicId} label={item.name} active={branchId === item.publicId} onPress={() => {
          if (item.publicId === branchId) return;
          slotRequest.current++; setSearching(false); setBranchId(item.publicId); setServiceId('');
          setServiceCatalog(null); setSlots([]); setSlotsFor('');
          setServiceError(null); setDoctorFilter(null);
        }} />)}</View>}
    {rescheduling && !hasBranch && <Text style={styles.warning}>Liên hệ chi nhánh để được hỗ trợ đổi lịch.</Text>}
    <Text style={styles.label}>Dịch vụ</Text>
    {servicesLoading ? <View style={styles.serviceLoading}><ActivityIndicator color="#167665" />
      <Text style={styles.muted}>Đang tải dịch vụ…</Text></View>
      : serviceError ? <View style={styles.serviceError}><Text style={styles.errorText}>{serviceError}</Text>
        <Pressable onPress={() => setServiceReload((value) => value + 1)}><Text style={styles.link}>Thử lại</Text></Pressable></View>
      : services.length ? <><View style={styles.wrap}>{services.map((item) =>
        <Chip key={item.publicId} label={`${item.name} · ${item.code} · ${item.durationMinutes} phút · ${money(item.price.amount)}`} active={serviceId === item.publicId}
          onPress={() => { slotRequest.current++; setSearching(false); setServiceId(item.publicId); setDoctorFilter(null);
            setSlots([]); setSlotsFor(''); setBookingError(null); setNotice(null); }} />)}</View>
        {selectedService && <Text style={styles.selectedService}>✓ Đã chọn: {selectedService.name}</Text>}</>
        : <Text style={styles.empty}>Chi nhánh này chưa có dịch vụ đang mở đặt lịch.</Text>}
    {serviceCatalog?.branchId === branchId && serviceId && !selectedService && <Text style={styles.warning}>
      Dịch vụ đã chọn hiện không nhận đặt lịch tại chi nhánh này. Hãy chọn dịch vụ khác để tìm giờ.</Text>}
    {selectedService && selectedService.type !== 'CONSULTATION'
      && <Text style={styles.muted}>Chọn giờ trống để xem phòng thực hiện dịch vụ.</Text>}
    <Text style={styles.label}>Ngày khám</Text><TextInput style={styles.input} value={date} onChangeText={(value) => {
      slotRequest.current++; setSearching(false); setDate(value); setSlots([]); setSlotsFor('');
    }}
      keyboardType="numbers-and-punctuation" placeholder="YYYY-MM-DD" />
    {!rescheduling && <><Text style={styles.label}>Lý do khám (không bắt buộc)</Text><TextInput style={[styles.input, styles.multiline]}
      value={complaint} onChangeText={setComplaint} multiline maxLength={1000} /></>}
    <Pressable disabled={searching || servicesLoading || !canSearchSlots}
      style={[styles.button, (searching || servicesLoading || !canSearchSlots) && styles.disabled]} onPress={() => void findSlots()}>
      {searching ? <ActivityIndicator color="white" /> : <Text style={styles.buttonText}>Tìm khung giờ trống</Text>}
    </Pressable>
    {bookingError && !bookingErrorSlotId && <Text accessibilityRole="alert" style={styles.error}>{bookingError}</Text>}
    {notice && <Text accessibilityRole="alert" style={styles.success}>{notice}</Text>}

    <View style={styles.slotList}>{visibleSlots.map((item) => <View key={item.publicId} style={styles.slotCard}>
      <View><Text style={styles.cardTitle}>{item.serviceDateLocal} · {item.startTimeLocal} – {item.endTimeLocal}</Text>
        <Text style={styles.muted}>{item.branch.name} · {item.service.name}</Text>
        <Text style={styles.muted}>{selectedService?.type === 'CONSULTATION'
          ? `${item.doctor.name} · ${item.room.name}` : `Phòng: ${item.room.name}`}</Text>
        <Text style={styles.slotPrice}>Giá dịch vụ: {money(item.service.price.amount)}</Text></View>
      <Pressable accessibilityRole="button" disabled={attemptBusy || Boolean(pending)}
        style={[styles.slotButton, (attemptBusy || pending) && styles.disabled]} onPress={() => void chooseSlot(item)}>
        {submittingSlotId === item.publicId ? <ActivityIndicator color="white" />
          : <Text style={styles.buttonText}>{rescheduling ? 'Chuyển lịch' : 'Giữ chỗ'}</Text>}</Pressable>
      {bookingError && bookingErrorSlotId === item.publicId
        && <Text accessibilityRole="alert" style={styles.error}>{bookingError}</Text>}
    </View>)}</View>
    {visibleSlots.length === 0 && !searching && <Text style={styles.empty}>
      {slotsFor === slotFilter ? 'Không còn khung giờ trống cho lựa chọn này. Hãy chọn ngày hoặc dịch vụ khác.'
        : 'Tìm lịch để xem các khung giờ đang trống.'}</Text>}

    <Text style={styles.sectionTitle}>Lịch của bạn</Text>
    <View style={[styles.wrap, styles.appointmentViews]}>
      <Chip label="Sắp tới" active={appointmentView === 'upcoming'} onPress={() => setAppointmentView('upcoming')} />
      <Chip label="Lịch sử" active={appointmentView === 'history'} onPress={() => setAppointmentView('history')} />
    </View>
    {visibleAppointments.map(({ item, status }) => {
      const editable = canChange(item, now);
      return <View style={styles.appointmentCard} key={item.publicId}>
        <View style={styles.row}><Text style={styles.appointmentTitle}>{item.service.name}</Text>
          <Text style={[styles.badge, status === 'OVERDUE' && styles.overdueBadge]}>{appointmentStatusLabels[status]}</Text></View>
        <Text style={styles.date}>{item.serviceDateLocal} · {item.startTimeLocal} – {item.endTimeLocal}</Text>
        <Text style={styles.muted}>{item.doctor.fullName} · {item.branch.name} · {item.roomName}</Text>
        <Text style={styles.muted}>{item.code}</Text>
        {status === 'PENDING' && item.holdExpiresAtUtc && <Text style={styles.warning}>
          Giữ chỗ đến {new Date(item.holdExpiresAtUtc).toLocaleString('vi-VN')}</Text>}
        {editable ? <View style={styles.actions}>
          <Pressable accessibilityRole="button" style={styles.secondary} onPress={() => startReschedule(item)}>
            <Text style={styles.secondaryText}>Đổi lịch</Text></Pressable>
          <Pressable accessibilityRole="button" style={styles.danger} onPress={() => cancel(item)}>
            <Text style={styles.dangerText}>Hủy lịch</Text></Pressable>
        </View> : (status === 'PENDING' || status === 'CONFIRMED') && <Text style={styles.warning}>
          Liên hệ phòng khám nếu bạn cần đổi hoặc hủy lịch.</Text>}
      </View>;
    })}
    {!visibleAppointments.length && <Text style={styles.empty}>{appointmentView === 'upcoming'
      ? 'Bạn chưa có lịch khám sắp tới.' : 'Bạn chưa có lịch sử hẹn khám.'}</Text>}
  </ScrollView></SafeAreaView>;
}

function Chip({ label, active, onPress }: { label: string; active: boolean; onPress: () => void }) {
  return <Pressable accessibilityRole="radio" accessibilityState={{ selected: active }}
    style={[styles.chip, active && styles.chipActive]} onPress={onPress}>
    <Text style={[styles.chipText, active && styles.chipTextActive]}>{label}</Text></Pressable>;
}

const styles = StyleSheet.create({
  screen: { backgroundColor: '#f1f8f6', flex: 1 }, center: { alignItems: 'center', backgroundColor: '#f1f8f6', flex: 1, gap: 12, justifyContent: 'center' },
  page: { padding: 20, paddingBottom: 54 }, eyebrow: { color: '#15806f', fontSize: 12, fontWeight: '800', letterSpacing: 1.5 },
  heading: { color: '#183a45', fontSize: 27, fontWeight: '800', marginBottom: 8, marginTop: 8 },
  sectionTitle: { color: '#183a45', fontSize: 21, fontWeight: '800', marginBottom: 12, marginTop: 30 },
  label: { color: '#34535a', fontSize: 14, fontWeight: '700', marginBottom: 8, marginTop: 18 },
  muted: { color: '#60747a', fontSize: 14, lineHeight: 21 }, wrap: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  chip: { backgroundColor: 'white', borderColor: '#bfd5cf', borderRadius: 20, borderWidth: 1, maxWidth: '100%', paddingHorizontal: 13, paddingVertical: 9 },
  chipActive: { backgroundColor: '#167665', borderColor: '#167665' }, chipText: { color: '#34535a', flexShrink: 1, fontWeight: '700' }, chipTextActive: { color: 'white' },
  input: { backgroundColor: 'white', borderColor: '#c7dcd7', borderRadius: 12, borderWidth: 1, color: '#183a45', fontSize: 16, minHeight: 50, paddingHorizontal: 14, paddingVertical: 12 },
  multiline: { minHeight: 82, textAlignVertical: 'top' }, button: { alignItems: 'center', backgroundColor: '#167665', borderRadius: 13, justifyContent: 'center', marginTop: 18, minHeight: 50, padding: 13 },
  buttonText: { color: 'white', fontWeight: '800' }, disabled: { opacity: 0.6 }, slotList: { gap: 10, marginTop: 18 },
  slotCard: { alignItems: 'stretch', backgroundColor: 'white', borderColor: '#d7e6e2', borderRadius: 14, borderWidth: 1, padding: 15 },
  slotPrice: { color: '#17614f', fontSize: 13, fontWeight: '700', marginTop: 8 },
  slotButton: { alignItems: 'center', backgroundColor: '#167665', borderRadius: 10, justifyContent: 'center', marginTop: 12, minHeight: 44, paddingHorizontal: 14, paddingVertical: 11 },
  appointmentViews: { marginBottom: 12 }, appointmentCard: { backgroundColor: 'white', borderColor: '#d7e6e2', borderRadius: 15, borderWidth: 1, marginBottom: 11, padding: 16 },
  row: { alignItems: 'flex-start', flexDirection: 'row', flexWrap: 'wrap', gap: 8 }, cardTitle: { color: '#183a45', fontSize: 16, fontWeight: '800' },
  appointmentTitle: { color: '#183a45', flexGrow: 1, flexShrink: 1, fontSize: 16, fontWeight: '800' },
  date: { color: '#17614f', fontWeight: '800', marginBottom: 5, marginTop: 8 }, badge: { backgroundColor: '#dff3ec', borderRadius: 20, color: '#17614f', fontSize: 11, fontWeight: '800', maxWidth: '100%', paddingHorizontal: 9, paddingVertical: 5 },
  overdueBadge: { backgroundColor: '#fff6df', color: '#8a5c12' },
  actions: { flexDirection: 'row', flexWrap: 'wrap', gap: 10, marginTop: 14 }, secondary: { backgroundColor: '#e7f4f0', borderRadius: 10, paddingHorizontal: 14, paddingVertical: 10 },
  secondaryText: { color: '#167665', fontWeight: '800' }, danger: { backgroundColor: '#fff0ef', borderRadius: 10, paddingHorizontal: 14, paddingVertical: 10 }, dangerText: { color: '#a73531', fontWeight: '800' },
  warning: { color: '#8a5c12', marginTop: 8 }, empty: { color: '#70878b', fontStyle: 'italic', paddingVertical: 12 },
  serviceLoading: { alignItems: 'center', flexDirection: 'row', gap: 10, minHeight: 44 },
  serviceError: { alignItems: 'center', backgroundColor: '#fff0ef', borderRadius: 10, flexDirection: 'row', gap: 10, justifyContent: 'space-between', padding: 12 },
  errorText: { color: '#9d2c25', flex: 1, fontSize: 13 },
  selectedService: { color: '#17614f', fontSize: 13, fontWeight: '800', marginTop: 9 },
  error: { backgroundColor: '#fff0ef', borderRadius: 10, color: '#9d2c25', marginTop: 14, padding: 12 },
  success: { backgroundColor: '#dff3ec', borderRadius: 10, color: '#17614f', marginTop: 14, padding: 12 },
  banner: { alignItems: 'center', backgroundColor: '#fff6df', borderRadius: 12, flexDirection: 'row', justifyContent: 'space-between', marginTop: 14, padding: 14 },
  attempt: { backgroundColor: '#fff6df', borderRadius: 12, marginTop: 14, padding: 14 },
  link: { color: '#167665', fontWeight: '800' },
});
