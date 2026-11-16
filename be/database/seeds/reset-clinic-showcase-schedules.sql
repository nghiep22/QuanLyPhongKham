/* Reset D26 showcase schedules, slots and linked test appointments at MAIN only.
   Schedules linked to clinical encounters or arrivals are kept as history. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;

IF DB_NAME() <> N'PrivateClinicManagement'
    THROW 54120, N'Chỉ chạy reset trên PrivateClinicManagement ở môi trường development.', 1;

DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN');
IF @branch_id IS NULL THROW 54121, N'Không tìm thấy chi nhánh MAIN.', 1;

DECLARE @schedule_ids TABLE(id bigint PRIMARY KEY);
INSERT @schedule_ids(id)
SELECT w.working_schedule_id
FROM dbo.doctor_working_schedules w
JOIN dbo.doctors d ON d.doctor_id=w.doctor_id
JOIN dbo.employees e ON e.employee_id=d.employee_id
WHERE w.branch_id=@branch_id AND e.employee_code LIKE 'D26-EMP-%'
  AND NOT EXISTS (SELECT 1 FROM dbo.appointment_slots s
      WHERE s.working_schedule_id=w.working_schedule_id
        AND s.walk_in_encounter_id IS NOT NULL)
  AND NOT EXISTS (SELECT 1 FROM dbo.appointment_slots s
      JOIN dbo.appointments a ON a.slot_id=s.slot_id
      WHERE s.working_schedule_id=w.working_schedule_id
        AND (EXISTS (SELECT 1 FROM dbo.encounters c WHERE c.appointment_id=a.appointment_id)
          OR EXISTS (SELECT 1 FROM dbo.reception_arrivals r WHERE r.appointment_id=a.appointment_id)));

DECLARE @slot_ids TABLE(id bigint PRIMARY KEY);
INSERT @slot_ids(id)
SELECT s.slot_id FROM dbo.appointment_slots s
JOIN @schedule_ids w ON w.id=s.working_schedule_id;

DECLARE @appointment_ids TABLE(id bigint PRIMARY KEY);
INSERT @appointment_ids(id)
SELECT a.appointment_id FROM dbo.appointments a
JOIN @slot_ids s ON s.id=a.slot_id;

IF EXISTS (SELECT 1 FROM dbo.appointments a JOIN @appointment_ids x ON x.id=a.appointment_id
    WHERE a.appointment_code NOT LIKE 'D26-WK-%' AND a.occupies_slot=1
      AND a.scheduled_start_utc>SYSUTCDATETIME()
      AND (a.status='CONFIRMED'
        OR (a.status='PENDING' AND a.hold_expires_at_utc>SYSUTCDATETIME())))
    THROW 54124, N'Có lịch đặt hoặc giữ chỗ còn hiệu lực trên ca mẫu; chờ hoàn tất hoặc hết hạn trước khi reset.', 1;

IF EXISTS (SELECT 1 FROM dbo.encounters e JOIN @appointment_ids a ON a.id=e.appointment_id)
   OR EXISTS (SELECT 1 FROM dbo.reception_arrivals r JOIN @appointment_ids a ON a.id=r.appointment_id)
   OR EXISTS (SELECT 1 FROM dbo.appointment_slots s JOIN @slot_ids x ON x.id=s.slot_id
              WHERE s.walk_in_encounter_id IS NOT NULL)
   OR EXISTS (SELECT 1 FROM dbo.appointment_reschedule_history h
              WHERE (h.old_slot_id IN (SELECT id FROM @slot_ids)
                  OR h.new_slot_id IN (SELECT id FROM @slot_ids))
                AND h.appointment_id NOT IN (SELECT id FROM @appointment_ids))
    THROW 54122, N'Ca mẫu có hồ sơ khám hoặc lịch sử đặt ngoài phạm vi reset; cần xử lý riêng.', 1;

BEGIN TRY
    BEGIN TRANSACTION;
    DELETE h FROM dbo.appointment_reschedule_history h JOIN @appointment_ids a ON a.id=h.appointment_id;
    DELETE h FROM dbo.appointment_status_history h JOIN @appointment_ids a ON a.id=h.appointment_id;
    DELETE a FROM dbo.appointments a JOIN @appointment_ids x ON x.id=a.appointment_id;
    DELETE s FROM dbo.appointment_slots s JOIN @slot_ids x ON x.id=s.slot_id;
    DELETE b FROM dbo.doctor_schedule_breaks b JOIN @schedule_ids x ON x.id=b.working_schedule_id;
    DELETE w FROM dbo.doctor_working_schedules w JOIN @schedule_ids x ON x.id=w.working_schedule_id;
    COMMIT TRANSACTION;
    DECLARE @schedule_count int=(SELECT COUNT(*) FROM @schedule_ids);
    DECLARE @slot_count int=(SELECT COUNT(*) FROM @slot_ids);
    DECLARE @appointment_count int=(SELECT COUNT(*) FROM @appointment_ids);
    PRINT CONCAT(N'Đã xóa ',@schedule_count,N' ca D26, ',@slot_count,N' slot và ',
        @appointment_count,N' lịch hẹn liên quan tại MAIN.');
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
