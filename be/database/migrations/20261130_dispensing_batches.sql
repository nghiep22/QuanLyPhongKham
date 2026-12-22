SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_dispensing_batches
    @actor_user_id bigint,
    @dispensation_public_id uniqueidentifier,
    @prescription_item_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint,@prescription_id bigint,@location_id bigint,@location_public_id uniqueidentifier,
            @session_status varchar(20),@prescription_status varchar(20),@active_counter bit,
            @valid_until date,@business_date date,@medicine_id bigint,@remaining decimal(18,3);

    SELECT @branch_id=d.branch_id,@prescription_id=p.prescription_id,@location_id=l.inventory_location_id,
           @location_public_id=l.public_id,@session_status=d.status,@prescription_status=p.status,
           @valid_until=p.valid_until,@active_counter=CASE WHEN l.is_active=1 AND l.is_dispensing=1 THEN 1 ELSE 0 END
    FROM dbo.dispensations d
    JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
    JOIN dbo.inventory_locations l ON l.inventory_location_id=d.inventory_location_id AND l.branch_id=d.branch_id
    WHERE d.public_id=@dispensation_public_id;
    IF @branch_id IS NULL THROW 53914,N'Không tìm thấy phiên cấp phát.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    SELECT @medicine_id=medicine_id,@remaining=prescribed_quantity-dispensed_quantity
    FROM dbo.prescription_items
    WHERE public_id=@prescription_item_public_id AND prescription_id=@prescription_id;
    IF @medicine_id IS NULL THROW 53914,N'Dòng kê không thuộc phiên cấp phát này.',1;
    IF @session_status<>'DRAFT' OR @active_counter=0 THROW 53325,N'Phiên cấp phát hoặc quầy không còn nhận cấp thuốc.',1;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF @prescription_status='EXPIRED' OR @valid_until<@business_date THROW 53330,N'Đơn thuốc đã hết hạn.',1;
    IF @prescription_status NOT IN ('ISSUED','PARTIALLY_DISPENSED') THROW 53326,N'Đơn thuốc không còn cho phép cấp.',1;

    SELECT CONVERT(varchar(36),mb.public_id) AS publicId,
           CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           CONVERT(varchar(36),@location_public_id) AS locationPublicId,
           mb.batch_number AS batchNumber,mb.expiry_date AS expiryDate,mb.status,
           CONVERT(varchar(30),mb.sale_price) AS salePrice,
           CONVERT(varchar(30),ib.quantity_on_hand) AS quantityOnHand,
           CONVERT(varchar(30),ib.available_quantity) AS availableQuantity
    FROM dbo.inventory_balances ib
    JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=ib.medicine_batch_id
    JOIN dbo.medicines m ON m.medicine_id=mb.medicine_id
    WHERE ib.inventory_location_id=@location_id AND mb.medicine_id=@medicine_id AND @remaining>0
      AND mb.status='AVAILABLE' AND mb.expiry_date>@business_date AND ib.available_quantity>0
    ORDER BY mb.expiry_date,mb.batch_number,mb.medicine_batch_id;
END;
GO

GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_dispensing_batches TO clinic_api_executor;
GO
