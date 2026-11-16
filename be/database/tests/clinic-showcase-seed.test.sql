/* Run from repository root: sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\tests\clinic-showcase-seed.test.sql */
SET XACT_ABORT ON;
BEGIN TRANSACTION;
GO
:r .\be\database\seeds\reset-clinic-showcase-schedules.sql
GO
:r .\be\database\seeds\clinic-showcase-data.sql
GO
:r .\be\database\seeds\clinic-showcase-data.sql
GO
DECLARE @week_start date=CONVERT(date,GETDATE());
DECLARE @main_branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN');
IF (SELECT COUNT(*) FROM dbo.medicines WHERE medicine_code LIKE 'D26-MED-%')<>40
   OR (SELECT COUNT(*) FROM dbo.appointments
       WHERE appointment_code LIKE 'D26-WK-%'
         AND scheduled_start_utc>=DATEADD(hour,1,CAST(@week_start AS datetime2))
         AND scheduled_start_utc<DATEADD(hour,1,DATEADD(day,7,CAST(@week_start AS datetime2))))<>14
   OR (SELECT COUNT(*) FROM dbo.appointment_slots s
       JOIN dbo.doctors d ON d.doctor_id=s.doctor_id
       JOIN dbo.employees e ON e.employee_id=d.employee_id
       WHERE s.branch_id=@main_branch_id AND e.employee_code LIKE 'D26-EMP-%'
         AND s.service_date_local BETWEEN @week_start AND DATEADD(day,6,@week_start)
         AND s.start_time_local>=CONVERT(time,'08:00')
         AND s.start_time_local<CONVERT(time,'20:00'))<>1680
   OR (SELECT COUNT(*) FROM dbo.doctor_working_schedules w
       JOIN dbo.doctors d ON d.doctor_id=w.doctor_id
       JOIN dbo.employees e ON e.employee_id=d.employee_id
       WHERE w.branch_id=@main_branch_id AND e.employee_code LIKE 'D26-EMP-%'
         AND w.effective_from BETWEEN @week_start AND DATEADD(day,6,@week_start)
         AND w.effective_to=w.effective_from)<>280
   OR EXISTS (SELECT 1 FROM dbo.services svc
       LEFT JOIN dbo.doctor_services ds ON ds.service_id=svc.service_id AND ds.is_active=1
       WHERE svc.service_code LIKE 'D26-SVC-%'
       GROUP BY svc.service_id HAVING COUNT(DISTINCT ds.doctor_id)<>2)
   OR EXISTS (SELECT 1 FROM dbo.services svc
       JOIN dbo.doctor_services ds ON ds.service_id=svc.service_id AND ds.is_active=1
       JOIN dbo.doctor_working_schedules w ON w.doctor_id=ds.doctor_id
         AND w.branch_id=@main_branch_id AND w.effective_from=@week_start
         AND w.effective_to=@week_start AND w.is_active=1
       WHERE svc.service_code LIKE 'D26-SVC-%'
       GROUP BY svc.service_id
       HAVING COUNT(DISTINCT ds.doctor_id)<>2 OR COUNT(DISTINCT w.room_id)<>1
          OR COUNT(DISTINCT CASE WHEN w.local_start_time=CONVERT(time,'08:00') THEN w.doctor_id END)<>1
          OR COUNT(DISTINCT CASE WHEN w.local_start_time=CONVERT(time,'14:00') THEN w.doctor_id END)<>1)
   OR (SELECT COUNT(DISTINCT w.room_id)
       FROM dbo.doctor_working_schedules w JOIN dbo.doctors d ON d.doctor_id=w.doctor_id
       JOIN dbo.employees e ON e.employee_id=d.employee_id
       WHERE w.branch_id=@main_branch_id AND e.employee_code LIKE 'D26-EMP-%'
         AND w.effective_from=@week_start AND w.local_start_time=CONVERT(time,'08:00'))<>20
   OR (SELECT COUNT(*) FROM dbo.services svc WHERE svc.service_code LIKE 'D26-SVC-%')<>20
   OR EXISTS (SELECT 1 FROM (VALUES(0),(1),(2),(3),(4),(5),(6)) day_of_week(n)
       OUTER APPLY (SELECT COUNT(*) AS booked_count FROM dbo.appointments a
           JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
           WHERE a.branch_id=@main_branch_id AND a.appointment_code LIKE 'D26-WK-%'
             AND s.service_date_local=DATEADD(day,day_of_week.n,@week_start)) bookings
       WHERE bookings.booked_count<>2)
   OR EXISTS (SELECT 1 FROM dbo.rooms r WHERE r.branch_id=@main_branch_id
       AND r.room_code LIKE 'D26-CONS-%' AND r.capacity<>1)
   OR NOT EXISTS (SELECT 1 FROM dbo.v_available_appointment_slots v
       WHERE v.branch_code='MAIN' AND v.service_code='D26-SVC-20'
         AND v.service_date_local=DATEADD(day,1,@week_start)
         AND v.start_time_local=CONVERT(time,'08:00'))
   OR NOT EXISTS (SELECT 1 FROM dbo.v_available_appointment_slots v
       WHERE v.branch_code='MAIN' AND v.service_code='D26-SVC-20'
         AND v.service_date_local=DATEADD(day,1,@week_start)
         AND v.start_time_local=CONVERT(time,'19:00'))
   OR EXISTS (SELECT 1 FROM dbo.v_available_appointment_slots v
       WHERE v.branch_code='MAIN' AND v.service_code LIKE 'D26-SVC-%'
         AND v.service_date_local BETWEEN @week_start AND DATEADD(day,6,@week_start)
       GROUP BY v.service_code,v.service_date_local,v.start_time_local
       HAVING COUNT(*)>1)
   OR EXISTS (SELECT 1 FROM dbo.inventory_balances b
       JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=b.medicine_batch_id
       WHERE mb.batch_number LIKE 'D26-LOT-%' AND b.quantity_on_hand<0)
    THROW 54110, N'Seed không idempotent hoặc tồn kho không hợp lệ.', 1;
ROLLBACK TRANSACTION;
PRINT N'PASS: seed chạy hai lần trong transaction, kiểm tra khóa và rollback thành công.';
