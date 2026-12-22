/* DEVELOPMENT ONLY. Synthetic catalog, prices and coverage; not a clinical tariff.
   Additive/idempotent: never deletes existing services, prices, rooms or history.
   Requires clinic-showcase-data.sql for the D26 demo workforce. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;
IF DB_NAME() NOT IN (N'PrivateClinicManagement',N'ClinicRoomRoutingRegression_20261127')
    THROW 53900,N'Chỉ chạy seed trên database development hoặc regression đã chỉ định.',1;
IF OBJECT_ID(N'dbo.room_service_assignments',N'U') IS NULL
    THROW 53900,N'Cần migration tiếp nhận theo phòng trước.',1;
DECLARE @branch bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN' AND is_active=1),
        @actor bigint=(SELECT TOP(1) u.user_id FROM dbo.users u JOIN dbo.user_roles ur ON ur.user_id=u.user_id
          JOIN dbo.roles r ON r.role_id=ur.role_id WHERE u.status='ACTIVE' AND ur.is_active=1
            AND r.role_code='ADMIN' AND ur.branch_id IS NULL ORDER BY u.user_id);
IF @branch IS NULL OR @actor IS NULL THROW 53900,N'Thiếu MAIN hoặc Admin cho dữ liệu development.',1;
IF (SELECT COUNT(*) FROM dbo.employees WHERE employee_code LIKE 'D26-EMP-%')<40
    THROW 53900,N'Cần seed nhân sự minh họa clinic-showcase-data trước.',1;
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
DECLARE @categories TABLE(code varchar(30),name nvarchar(150));
INSERT @categories VALUES('C247-EXAM',N'Khám chuyên khoa'),('C247-XRAY',N'X-quang'),
 ('C247-US',N'Siêu âm'),('C247-LAB',N'Xét nghiệm'),('C247-FUNCTION',N'Thăm dò chức năng'),
 ('C247-ENDO',N'Nội soi'),('C247-PROC',N'Thủ thuật');
DECLARE @rooms TABLE(code varchar(30),name nvarchar(150),kind varchar(30),doctor_no int NULL);
INSERT @rooms VALUES
 ('C247-NOI',N'Phòng khám Nội / Tổng quát','CONSULTATION',1),
 ('C247-NGOAI',N'Phòng khám Ngoại','CONSULTATION',6),
 ('C247-NHI',N'Phòng khám Nhi','CONSULTATION',2),
 ('C247-SAN',N'Phòng khám Sản phụ khoa','CONSULTATION',16),
 ('C247-TMH',N'Phòng khám Tai mũi họng','CONSULTATION',3),
 ('C247-RHM',N'Phòng khám Răng hàm mặt','CONSULTATION',17),
 ('C247-MAT',N'Phòng khám Mắt','CONSULTATION',18),
 ('C247-DA',N'Phòng khám Da liễu','CONSULTATION',4),
 ('C247-XRAY',N'Phòng X-quang','IMAGING',7),
 ('C247-US',N'Phòng Siêu âm','IMAGING',39),
 ('C247-LAB',N'Phòng Lấy mẫu / Xét nghiệm','LAB',23),
 ('C247-ECG',N'Phòng Thăm dò chức năng','PROCEDURE',37),
 ('C247-ENDO',N'Phòng Nội soi','PROCEDURE',24),
 ('C247-PROC',N'Phòng Thủ thuật','PROCEDURE',25),
 ('C247-EMERGENCY',N'Phòng Cấp cứu ban đầu','PROCEDURE',26),
 ('C247-RECEPTION',N'Quầy Tiếp nhận','OTHER',NULL),
 ('C247-CASHIER',N'Quầy Thu ngân','OTHER',NULL),
 ('C247-PHARMACY',N'Quầy Thuốc','PHARMACY',NULL),
 ('C247-WAITING',N'Khu Chờ','OTHER',NULL),
 ('C247-VITALS',N'Khu Đo sinh hiệu','OTHER',NULL),
 ('C247-OBSERVE',N'Phòng Theo dõi','OTHER',NULL);
DECLARE @services TABLE(code varchar(30),name nvarchar(200),category varchar(30),kind varchar(30),
  room varchar(30),price decimal(19,2));
INSERT @services VALUES
 ('C247-KHAM-NOI',N'Khám Nội tổng quát','C247-EXAM','CONSULTATION','C247-NOI',200000),
 ('C247-KHAM-NGOAI',N'Khám Ngoại khoa','C247-EXAM','CONSULTATION','C247-NGOAI',220000),
 ('C247-KHAM-NHI',N'Khám Nhi khoa','C247-EXAM','CONSULTATION','C247-NHI',220000),
 ('C247-KHAM-SAN',N'Khám Sản phụ khoa','C247-EXAM','CONSULTATION','C247-SAN',250000),
 ('C247-KHAM-TMH',N'Khám Tai mũi họng','C247-EXAM','CONSULTATION','C247-TMH',220000),
 ('C247-KHAM-RHM',N'Khám Răng hàm mặt','C247-EXAM','CONSULTATION','C247-RHM',200000),
 ('C247-KHAM-MAT',N'Khám Mắt','C247-EXAM','CONSULTATION','C247-MAT',200000),
 ('C247-KHAM-DA',N'Khám Da liễu','C247-EXAM','CONSULTATION','C247-DA',220000),
 ('C247-XQ-HAM',N'Chụp X-quang xương hàm','C247-XRAY','IMAGING','C247-XRAY',200000),
 ('C247-XQ-GOI',N'Chụp X-quang đầu gối','C247-XRAY','IMAGING','C247-XRAY',180000),
 ('C247-XQ-NGUC',N'Chụp X-quang ngực thẳng','C247-XRAY','IMAGING','C247-XRAY',180000),
 ('C247-SA-BUNG',N'Siêu âm ổ bụng tổng quát','C247-US','IMAGING','C247-US',250000),
 ('C247-SA-GIAP',N'Siêu âm tuyến giáp','C247-US','IMAGING','C247-US',200000),
 ('C247-SA-THAI',N'Siêu âm thai','C247-US','IMAGING','C247-US',250000),
 ('C247-XN-MAU',N'Xét nghiệm công thức máu','C247-LAB','LAB','C247-LAB',120000),
 ('C247-XN-DUONG',N'Xét nghiệm đường huyết','C247-LAB','LAB','C247-LAB',65000),
 ('C247-XN-NUOCTIEU',N'Tổng phân tích nước tiểu','C247-LAB','LAB','C247-LAB',75000),
 ('C247-DIENTIM',N'Điện tâm đồ 12 chuyển đạo','C247-FUNCTION','PROCEDURE','C247-ECG',160000),
 ('C247-NS-TMH',N'Nội soi tai mũi họng','C247-ENDO','PROCEDURE','C247-ENDO',300000),
 ('C247-NS-DADAY',N'Nội soi dạ dày','C247-ENDO','PROCEDURE','C247-ENDO',800000),
 ('C247-THAYBANG',N'Thay băng vết thương','C247-PROC','PROCEDURE','C247-PROC',100000),
 ('C247-CATCHI',N'Cắt chỉ vết thương','C247-PROC','PROCEDURE','C247-PROC',100000);
BEGIN TRY
 BEGIN TRANSACTION;
 INSERT dbo.service_categories(category_code,category_name,display_order)
 SELECT code,name,10 FROM @categories c WHERE NOT EXISTS(SELECT 1 FROM dbo.service_categories x WHERE x.category_code=c.code);
 INSERT dbo.rooms(branch_id,room_code,room_name,room_type)
 SELECT @branch,code,name,kind FROM @rooms r WHERE NOT EXISTS(SELECT 1 FROM dbo.rooms x WHERE x.branch_id=@branch AND x.room_code=r.code);
 INSERT dbo.services(service_category_id,service_code,service_name,service_type,default_duration_min,current_price,requires_doctor)
 SELECT c.service_category_id,s.code,s.name,s.kind,20,s.price,1 FROM @services s
 JOIN dbo.service_categories c ON c.category_code=s.category
 WHERE NOT EXISTS(SELECT 1 FROM dbo.services x WHERE x.service_code=s.code);
 INSERT dbo.service_branch_prices(branch_id,service_id,price_amount,currency_code,effective_from,is_available)
 SELECT @branch,s.service_id,s.current_price,'VND',CONVERT(date,'20200101'),1
 FROM dbo.services s JOIN @services src ON src.code=s.service_code
 WHERE NOT EXISTS(SELECT 1 FROM dbo.service_branch_prices p WHERE p.branch_id=@branch AND p.service_id=s.service_id);
 INSERT dbo.room_service_assignments(room_id,service_id)
 SELECT r.room_id,s.service_id FROM @services src JOIN dbo.services s ON s.service_code=src.code
 JOIN dbo.rooms r ON r.room_code=src.room AND r.branch_id=@branch
 WHERE NOT EXISTS(SELECT 1 FROM dbo.room_service_assignments x WHERE x.room_id=r.room_id AND x.service_id=s.service_id);
 INSERT dbo.room_doctor_coverage(room_id,doctor_id)
 SELECT r.room_id,d.doctor_id FROM @rooms src JOIN dbo.rooms r ON r.room_code=src.code AND r.branch_id=@branch
 JOIN dbo.employees emp ON emp.employee_code=CONCAT('D26-EMP-',RIGHT(CONCAT('00',src.doctor_no),2))
 JOIN dbo.doctors d ON d.employee_id=emp.employee_id
 WHERE NOT EXISTS(SELECT 1 FROM dbo.room_doctor_coverage x WHERE x.room_id=r.room_id);
 INSERT dbo.doctor_services(doctor_id,service_id,is_active)
 SELECT DISTINCT coverage.doctor_id,rsa.service_id,1 FROM dbo.room_service_assignments rsa
 JOIN dbo.room_doctor_coverage coverage ON coverage.room_id=rsa.room_id
 JOIN dbo.rooms r ON r.room_id=rsa.room_id AND r.branch_id=@branch AND r.room_code LIKE 'C247-%'
 WHERE NOT EXISTS(SELECT 1 FROM dbo.doctor_services ds WHERE ds.doctor_id=coverage.doctor_id AND ds.service_id=rsa.service_id);
 EXEC dbo.sp_write_audit @actor,@branch,'CONTINUOUS_RECEPTION_CATALOG_SEEDED','BRANCH',@branch;
 COMMIT TRANSACTION;
END TRY
BEGIN CATCH
 IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
 THROW;
END CATCH;
SELECT (SELECT COUNT(*) FROM dbo.rooms WHERE branch_id=@branch AND room_code LIKE 'C247-%') AS rooms,
       (SELECT COUNT(*) FROM dbo.services WHERE service_code LIKE 'C247-%') AS services,
       (SELECT COUNT(*) FROM dbo.room_service_assignments rsa JOIN dbo.rooms r ON r.room_id=rsa.room_id
         WHERE r.branch_id=@branch AND r.room_code LIKE 'C247-%') AS mappings;
