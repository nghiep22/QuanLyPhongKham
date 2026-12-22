-- Local demo layout, chosen with user authorization; editable in Catalog.
-- Never overwrite an existing location or default-room choice.
SET NOCOUNT ON; SET XACT_ABORT ON; SET QUOTED_IDENTIFIER ON;
IF DB_NAME()<>N'PrivateClinicManagement' THROW 51000,N'Local demo database only.',1;
DECLARE @actor bigint=(SELECT user_id FROM dbo.users WHERE username='admin.demo'),
 @branch bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN');
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
BEGIN TRY
 BEGIN TRANSACTION;
 DECLARE @room bigint,@name nvarchar(150),@type varchar(30),@floor smallint,@capacity smallint,@active bit,@version varbinary(8),@description nvarchar(300);
 DECLARE room_cursor CURSOR LOCAL FAST_FORWARD FOR
 SELECT room_id,room_name,room_type,COALESCE(floor_no,CASE WHEN room_type='CONSULTATION' THEN 1 ELSE 0 END),capacity,is_active,row_ver,
 CONCAT(CASE WHEN room_type='CONSULTATION' THEN N'Khu A · theo biển chỉ dẫn phòng khám' WHEN room_type='LAB' THEN N'Khu B · quầy lấy mẫu và xét nghiệm'
 WHEN room_type='IMAGING' THEN N'Khu C · theo biển chẩn đoán hình ảnh' WHEN room_type='PROCEDURE' THEN N'Khu D · khu thủ thuật và thăm dò chức năng'
 WHEN room_type='PHARMACY' THEN N'Khu tiếp đón · cạnh quầy thu ngân' ELSE N'Khu tiếp đón · gần sảnh chính' END,N' · Mã phòng ',room_code)
 FROM dbo.rooms WHERE branch_id=@branch AND location_description IS NULL;
 OPEN room_cursor;
 FETCH NEXT FROM room_cursor INTO @room,@name,@type,@floor,@capacity,@active,@version,@description;
 WHILE @@FETCH_STATUS=0 BEGIN
  EXEC dbo.sp_update_room @actor_user_id=@actor,@branch_id=@branch,@room_id=@room,@room_name=@name,@room_type=@type,
   @floor_no=@floor,@capacity=@capacity,@is_active=@active,@expected_row_ver=@version,@location_description=@description;
  FETCH NEXT FROM room_cursor INTO @room,@name,@type,@floor,@capacity,@active,@version,@description;
 END;
 CLOSE room_cursor; DEALLOCATE room_cursor;
 -- Showcase services have an explicitly corresponding D26 room.
 INSERT dbo.room_service_assignments(room_id,service_id)
 SELECT r.room_id,s.service_id FROM dbo.services s JOIN dbo.rooms r ON r.branch_id=@branch
  AND r.room_code=CONCAT('D26-CONS-',RIGHT(s.service_code,2))
 WHERE s.service_code LIKE 'D26-SVC-%' AND r.is_active=1 AND s.is_active=1
  AND NOT EXISTS(SELECT 1 FROM dbo.room_service_assignments a WHERE a.room_id=r.room_id AND a.service_id=s.service_id);
 -- A doctor already assigned to the service may cover its demo room; no role/account changes.
 INSERT dbo.room_doctor_coverage(room_id,doctor_id)
 SELECT r.room_id,staff.doctor_id FROM dbo.rooms r
 CROSS APPLY(SELECT TOP(1) ds.doctor_id FROM dbo.room_service_assignments a JOIN dbo.doctor_services ds ON ds.service_id=a.service_id AND ds.is_active=1
 JOIN dbo.doctors d ON d.doctor_id=ds.doctor_id AND d.is_active=1 JOIN dbo.employees emp ON emp.employee_id=d.employee_id AND emp.is_active=1
 JOIN dbo.users u ON u.user_id=emp.user_id AND u.status='ACTIVE'
 WHERE a.room_id=r.room_id AND a.is_active=1 ORDER BY ds.doctor_id) staff
 WHERE r.branch_id=@branch AND r.room_code LIKE 'D26-CONS-%'
 AND NOT EXISTS(SELECT 1 FROM dbo.room_doctor_coverage c WHERE c.room_id=r.room_id);
 DECLARE @service bigint,@rid uniqueidentifier;
 DECLARE defaults_cursor CURSOR LOCAL FAST_FORWARD FOR
 SELECT a.service_id,r.public_id FROM dbo.room_service_assignments a JOIN dbo.rooms r ON r.room_id=a.room_id
 JOIN dbo.services s ON s.service_id=a.service_id AND s.is_active=1
 WHERE r.branch_id=@branch AND r.is_active=1 AND a.is_active=1
 AND (s.service_type='OTHER' OR r.room_type=CASE WHEN s.service_type='VACCINATION' THEN 'PROCEDURE' ELSE s.service_type END)
 AND NOT EXISTS(SELECT 1 FROM dbo.service_default_rooms cfg WHERE cfg.branch_id=@branch AND cfg.service_id=a.service_id)
 AND 1=(SELECT COUNT(*) FROM dbo.room_service_assignments x JOIN dbo.rooms xr ON xr.room_id=x.room_id
 WHERE x.service_id=a.service_id AND x.is_active=1 AND xr.branch_id=@branch AND xr.is_active=1);
 OPEN defaults_cursor;
 FETCH NEXT FROM defaults_cursor INTO @service,@rid;
 WHILE @@FETCH_STATUS=0 BEGIN
 EXEC dbo.sp_set_service_default_room @actor_user_id=@actor,@branch_id=@branch,@service_id=@service,@room_public_id=@rid;
 FETCH NEXT FROM defaults_cursor INTO @service,@rid;
 END;
 CLOSE defaults_cursor; DEALLOCATE defaults_cursor;
 COMMIT;
END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; THROW; END CATCH;
SELECT COUNT(*) AS configured_defaults FROM dbo.service_default_rooms WHERE branch_id=@branch;
