-- NV-08: việc đang mở xếp trước lịch sử, trả dư một dòng để báo còn dữ liệu, tìm được mục ngoài giới hạn.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_encounters
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @statuses varchar(200),
    @query nvarchar(100)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @query=NULLIF(TRIM(@query),N'');
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @doctor_id bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees emp ON emp.employee_id=d.employee_id
                WHERE emp.user_id=@actor_user_id AND emp.is_active=1 AND emp.employment_status='ACTIVE' AND d.is_active=1);
    IF @branch_id IS NULL THROW 53801,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_id IS NULL THROW 53260,N'Chỉ bác sĩ có hồ sơ nhân sự được xem danh sách lượt khám.',1;
    -- API trả 100 dòng; dòng thứ 101 chỉ báo còn dữ liệu.
    SELECT TOP(101) CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.encounter_source AS source,e.status,e.arrived_at_utc AS arrivedAtUtc,
           e.started_at_utc AS startedAtUtc,e.completed_at_utc AS completedAtUtc,e.chief_complaint AS chiefComplaint,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,
           qt.display_number AS queueDisplayNumber,qt.status AS queueStatus
    FROM dbo.encounters e JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
    WHERE e.branch_id=@branch_id AND e.attending_doctor_id=@doctor_id
      AND e.status IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@statuses,','))
      AND (@query IS NULL OR CHARINDEX(@query,e.encounter_code)>0 OR CHARINDEX(@query,p.patient_code)>0 OR CHARINDEX(@query,p.full_name)>0)
    ORDER BY CASE e.status WHEN 'IN_PROGRESS' THEN 0 WHEN 'WAITING' THEN 1 WHEN 'COMPLETED' THEN 2 ELSE 3 END,
             e.arrived_at_utc DESC,e.encounter_id DESC;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_service_prepayments
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@query nvarchar(100)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @query=NULLIF(TRIM(@query),N'');
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    -- API trả 200 dòng; dòng thứ 201 chỉ báo còn dữ liệu.
    SELECT TOP (201) CONVERT(varchar(36),es.public_id) AS publicId,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           p.full_name AS patientName,p.patient_code AS patientCode,
           es.service_name_snapshot AS serviceName,es.service_code_snapshot AS serviceCode,
           CONVERT(varchar(30),es.line_amount) AS amount,es.status,
           q.display_number AS displayNumber,d_emp.full_name AS doctorName,
           CONVERT(varchar(36),dest.public_id) AS destinationRoomPublicId,es.destination_room_name_snapshot AS destinationRoomName,
           es.destination_location_snapshot AS destinationRoomLocation,
           dbo.fn_clinic_service_payment_number(es.encounter_service_id) AS paymentNumber,pay.paid_at_utc AS paidAtUtc
    FROM dbo.encounter_services es
    LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id
    JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees d_emp ON d_emp.employee_id=d.employee_id
    LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=esp.payment_id AND pay.status='SUCCEEDED'
    WHERE e.branch_id=@branch_id AND e.status IN ('IN_PROGRESS','COMPLETED','SIGNED') AND (es.requires_prepayment=1 OR (es.service_type_snapshot<>'CONSULTATION' AND es.line_amount>0 AND es.status IN('ORDERED','IN_PROGRESS')))
      AND es.status IN ('ORDERED','IN_PROGRESS','COMPLETED')
      AND (@query IS NULL OR CHARINDEX(@query,e.encounter_code)>0 OR CHARINDEX(@query,p.patient_code)>0 OR CHARINDEX(@query,p.full_name)>0 OR CHARINDEX(@query,q.display_number)>0)
    ORDER BY CASE WHEN pay.payment_id IS NULL THEN 0 ELSE 1 END,es.ordered_at_utc DESC,es.encounter_service_id DESC;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_pharmacy_workspace
    @actor_user_id bigint,@branch_public_id uniqueidentifier,
    @query nvarchar(100)=NULL,@encounter_public_id uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @query=NULLIF(TRIM(@query),N'');
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53902,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code IN ('PRESCRIPTIONS_WRITE','PHARMACY_DISPENSE','INVENTORY_MANAGE')
       AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
        THROW 51002,N'Không có quyền nhà thuốc tại chi nhánh.',1;
    DECLARE @can_dispense bit=0,@can_inventory bit=0,@doctor_id bigint;
    IF EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code='PHARMACY_DISPENSE' AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
       SET @can_dispense=1;
    IF EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code='INVENTORY_MANAGE' AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
       SET @can_inventory=1;
    SELECT @doctor_id=d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id
    WHERE e.user_id=@actor_user_id;
    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),l.public_id) AS publicId,l.location_code AS code,
           l.location_name AS name,l.location_type AS type,l.is_dispensing AS isDispensing
    FROM dbo.inventory_locations l WHERE l.branch_id=@branch_id AND l.is_active=1
    ORDER BY l.is_dispensing DESC,l.location_name;
    -- Danh mục không cắt: thuốc bị thiếu ở đây thì không thể kê hoặc nhập kho.
    SELECT CONVERT(varchar(36),m.public_id) AS publicId,m.medicine_code AS code,
           m.generic_name AS genericName,m.brand_name AS brandName,m.active_ingredient AS activeIngredient,
           m.strength,m.dosage_form AS dosageForm,m.route,m.base_unit AS baseUnit,
           CONVERT(varchar(30),m.current_sale_price) AS salePrice,m.is_active AS isActive,
           JSON_QUERY(COALESCE((SELECT a.canonical_name AS allergenName
               FROM dbo.medicine_allergens ma JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id
               WHERE ma.medicine_id=m.medicine_id AND ma.is_active=1 AND a.is_active=1
               ORDER BY a.canonical_name FOR JSON PATH),N'[]')) AS allergensJson
    FROM dbo.medicines m WHERE m.is_active=1 ORDER BY m.generic_name,m.medicine_id;
    -- Mọi lô còn tồn hoặc còn hạn đều có mặt; chỉ bỏ lô đã hết hạn và hết tồn.
    SELECT CONVERT(varchar(36),mb.public_id) AS publicId,
           CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           CONVERT(varchar(36),l.public_id) AS locationPublicId,
           mb.batch_number AS batchNumber,mb.expiry_date AS expiryDate,mb.status,
           CONVERT(varchar(30),mb.sale_price) AS salePrice,
           CONVERT(varchar(30),COALESCE(ib.quantity_on_hand,0)) AS quantityOnHand,
           CONVERT(varchar(30),COALESCE(ib.available_quantity,0)) AS availableQuantity
    FROM dbo.medicine_batches mb
    JOIN dbo.medicines m ON m.medicine_id=mb.medicine_id
    CROSS JOIN dbo.inventory_locations l
    LEFT JOIN dbo.inventory_balances ib ON ib.medicine_batch_id=mb.medicine_batch_id
        AND ib.inventory_location_id=l.inventory_location_id
    WHERE l.branch_id=@branch_id AND l.is_active=1 AND (@can_dispense=1 OR @can_inventory=1)
      AND (ib.quantity_on_hand>0 OR mb.expiry_date>@business_date)
      AND (ib.medicine_batch_id IS NOT NULL OR (mb.origin_branch_id=@branch_id
        AND l.inventory_location_id=(SELECT MIN(x.inventory_location_id) FROM dbo.inventory_locations x
            WHERE x.branch_id=@branch_id AND x.is_active=1)
        AND NOT EXISTS (SELECT 1 FROM dbo.inventory_balances ib2
            JOIN dbo.inventory_locations l2 ON l2.inventory_location_id=ib2.inventory_location_id
            WHERE ib2.medicine_batch_id=mb.medicine_batch_id AND l2.branch_id=@branch_id)))
    ORDER BY mb.expiry_date,mb.medicine_batch_id;
    -- API trả 150 đơn; dòng thứ 151 chỉ báo còn dữ liệu.
    SELECT TOP(151) CONVERT(varchar(36),p.public_id) AS publicId,p.prescription_code AS code,
           p.status,CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           CONVERT(varchar(36),pat.public_id) AS patientPublicId,pat.patient_code AS patientCode,
           pat.full_name AS patientName,p.issued_at_utc AS issuedAtUtc,p.valid_until AS validUntil,
           COUNT(pi.prescription_item_id) AS itemCount
    FROM dbo.prescriptions p JOIN dbo.encounters e ON e.encounter_id=p.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=p.patient_id
    LEFT JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
    WHERE p.branch_id=@branch_id AND (@can_dispense=1 OR @can_inventory=1 OR p.doctor_id=@doctor_id)
      AND (@query IS NULL OR CHARINDEX(@query,p.prescription_code)>0 OR CHARINDEX(@query,pat.patient_code)>0 OR CHARINDEX(@query,pat.full_name)>0)
    GROUP BY p.public_id,p.prescription_code,p.status,e.public_id,pat.public_id,pat.patient_code,
             pat.full_name,p.issued_at_utc,p.valid_until,p.created_at_utc,p.prescription_id
    ORDER BY CASE WHEN e.public_id=@encounter_public_id THEN 0
                  WHEN p.status IN ('DRAFT','ISSUED','PARTIALLY_DISPENSED') THEN 1
                  WHEN EXISTS (SELECT 1 FROM dbo.dispensations d WHERE d.prescription_id=p.prescription_id
                      AND d.status='COMPLETED' AND d.handed_over_at_utc IS NULL) THEN 1 ELSE 2 END,
             p.created_at_utc DESC,p.prescription_id DESC;
    SELECT CONVERT(varchar(36),m.public_id) AS medicinePublicId,m.generic_name AS medicineName,
           SUM(ib.available_quantity) AS availableQuantity,m.reorder_level AS reorderLevel
    FROM dbo.medicines m JOIN dbo.medicine_batches mb ON mb.medicine_id=m.medicine_id
    JOIN dbo.inventory_balances ib ON ib.medicine_batch_id=mb.medicine_batch_id
    JOIN dbo.inventory_locations l ON l.inventory_location_id=ib.inventory_location_id
    WHERE l.branch_id=@branch_id AND l.is_dispensing=1 AND l.is_active=1
      AND mb.status='AVAILABLE' AND mb.expiry_date>@business_date AND (@can_dispense=1 OR @can_inventory=1)
    GROUP BY m.public_id,m.generic_name,m.reorder_level
    HAVING SUM(ib.available_quantity)<=m.reorder_level;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_billing_workspace
    @actor_user_id bigint,@branch_public_id uniqueidentifier,
    @query nvarchar(100)=NULL,@encounter_public_id uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @query=NULLIF(TRIM(@query),N'');
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 54001,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code IN ('BILLING_MANAGE','PAYMENT_COLLECT','PAYMENT_REFUND')
       AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
        THROW 51002,N'Không có quyền thu ngân tại chi nhánh.',1;

    -- API trả 300 dòng mỗi danh sách; dòng thứ 301 chỉ báo còn dữ liệu.
    SELECT TOP(301) CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,e.status,
           e.completed_at_utc AS completedAtUtc,CONVERT(varchar(36),pat.public_id) AS patientPublicId,
           pat.patient_code AS patientCode,pat.full_name AS patientName,
           CONVERT(varchar(36),i.public_id) AS activeInvoicePublicId,i.status AS activeInvoiceStatus
    FROM dbo.encounters e JOIN dbo.patients pat ON pat.patient_id=e.patient_id
    LEFT JOIN dbo.invoices i ON i.encounter_id=e.encounter_id AND i.is_active_invoice=1
    WHERE e.branch_id=@branch_id AND e.status IN ('IN_PROGRESS','COMPLETED','SIGNED')
      AND (@query IS NULL OR CHARINDEX(@query,e.encounter_code)>0 OR CHARINDEX(@query,pat.patient_code)>0 OR CHARINDEX(@query,pat.full_name)>0)
    ORDER BY CASE WHEN e.public_id=@encounter_public_id THEN 0
                  WHEN i.invoice_id IS NULL OR i.status IN ('DRAFT','ISSUED','PARTIALLY_PAID') THEN 1 ELSE 2 END,
             COALESCE(e.completed_at_utc,e.started_at_utc,e.arrived_at_utc) DESC,e.encounter_id DESC;

    SELECT TOP(301) CONVERT(varchar(36),i.public_id) AS publicId,i.invoice_number AS number,i.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           CONVERT(varchar(36),pat.public_id) AS patientPublicId,pat.patient_code AS patientCode,
           pat.full_name AS patientName,'VND' AS currency,CONVERT(varchar(30),i.patient_payable_amount) AS patientPayableAmount,
           CONVERT(varchar(30),bal.paid_amount) AS paidAmount,
           CONVERT(varchar(30),bal.refunded_amount) AS refundedAmount,
           CONVERT(varchar(30),bal.balance_due) AS balanceDue,i.issued_at_utc AS issuedAtUtc,
           i.created_at_utc AS createdAtUtc
    FROM dbo.invoices i JOIN dbo.encounters e ON e.encounter_id=i.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=i.patient_id
    JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
    WHERE i.branch_id=@branch_id
      AND (@query IS NULL OR CHARINDEX(@query,i.invoice_number)>0 OR CHARINDEX(@query,e.encounter_code)>0 OR CHARINDEX(@query,pat.patient_code)>0 OR CHARINDEX(@query,pat.full_name)>0)
    ORDER BY CASE WHEN e.public_id=@encounter_public_id THEN 0
                  WHEN i.status IN ('DRAFT','ISSUED','PARTIALLY_PAID') THEN 1 ELSE 2 END,
             i.created_at_utc DESC,i.invoice_id DESC;
END;
GO
