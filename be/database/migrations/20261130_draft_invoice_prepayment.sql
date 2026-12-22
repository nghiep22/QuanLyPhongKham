SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_invoice
    @actor_user_id bigint,@invoice_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint,@branch_id bigint;
    SELECT @invoice_id=invoice_id,@branch_id=branch_id FROM dbo.invoices WHERE public_id=@invoice_public_id;
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code IN ('BILLING_MANAGE','PAYMENT_COLLECT','PAYMENT_REFUND')
       AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
        THROW 51002,N'Không có quyền đọc hóa đơn tại chi nhánh.',1;

    SELECT CONVERT(varchar(36),i.public_id) AS publicId,i.invoice_number AS number,i.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           CONVERT(varchar(36),pat.public_id) AS patientPublicId,pat.patient_code AS patientCode,
           pat.full_name AS patientName,CONVERT(varchar(36),old.public_id) AS supersedesInvoicePublicId,
           'VND' AS currency,CONVERT(varchar(30),i.subtotal_amount) AS subtotalAmount,
           CONVERT(varchar(30),i.discount_amount) AS discountAmount,
           CONVERT(varchar(30),i.tax_amount) AS taxAmount,
           CONVERT(varchar(30),i.total_amount) AS totalAmount,
           CONVERT(varchar(30),i.insurance_amount) AS insuranceAmount,
           CONVERT(varchar(30),i.patient_payable_amount) AS patientPayableAmount,
           CONVERT(varchar(30),bal.paid_amount) AS paidAmount,
           CONVERT(varchar(30),bal.refunded_amount) AS refundedAmount,
           CONVERT(varchar(30),bal.balance_due) AS balanceDue,
           CONVERT(varchar(30),CASE WHEN i.status='DRAFT' THEN prepaid.amount ELSE 0 END) AS unappliedPrepaymentAmount,
           CONVERT(varchar(30),CASE WHEN i.status='DRAFT' THEN
               CASE WHEN bal.balance_due>prepaid.amount THEN bal.balance_due-prepaid.amount ELSE 0 END
               ELSE bal.balance_due END) AS estimatedBalanceDue,
           i.issued_at_utc AS issuedAtUtc,i.due_at_utc AS dueAtUtc,i.voided_at_utc AS voidedAtUtc,
           i.void_reason AS voidReason,i.created_at_utc AS createdAtUtc
    FROM dbo.invoices i JOIN dbo.encounters e ON e.encounter_id=i.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=i.patient_id
    JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
    LEFT JOIN dbo.invoices old ON old.invoice_id=i.supersedes_invoice_id
    OUTER APPLY (SELECT COALESCE(SUM(funds.amount),0) AS amount FROM (
        SELECT p.amount-COALESCE(refunds.amount,0) AS amount
        FROM dbo.registration_prepayments rp JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS amount FROM dbo.registration_refunds rr
            JOIN dbo.payment_refunds pr ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
            WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) refunds
        WHERE rp.encounter_id=i.encounter_id AND rp.applied_invoice_id IS NULL
        UNION ALL
        SELECT p.amount FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        WHERE es.encounter_id=i.encounter_id AND esp.applied_invoice_id IS NULL
    ) funds) prepaid
    WHERE i.invoice_id=@invoice_id;

    SELECT CONVERT(varchar(36),ii.public_id) AS publicId,ii.item_type AS type,
           ii.item_code_snapshot AS code,ii.item_name_snapshot AS name,
           CONVERT(varchar(30),ii.quantity) AS quantity,CONVERT(varchar(30),ii.unit_price) AS unitPrice,
           CONVERT(varchar(30),ii.discount_amount) AS discountAmount,
           CONVERT(varchar(30),ii.tax_rate_percent) AS taxRatePercent,
           CONVERT(varchar(30),ii.line_total) AS lineTotal
    FROM dbo.invoice_items ii WHERE ii.invoice_id=@invoice_id ORDER BY ii.invoice_item_id;

    SELECT CONVERT(varchar(36),pa.public_id) AS publicId,
           CONVERT(varchar(36),p.public_id) AS paymentPublicId,p.payment_number AS number,
           CONVERT(varchar(30),pa.allocated_amount) AS amount,p.payment_method AS method,p.status,
           p.external_transaction_id AS externalTransactionId,p.paid_at_utc AS paidAtUtc,
           CONVERT(varchar(30),pa.allocated_amount-COALESCE(r.refunded,0)) AS refundableAmount
    FROM dbo.payment_allocations pa JOIN dbo.payments p ON p.payment_id=pa.payment_id
    OUTER APPLY (SELECT SUM(ra.refunded_amount) AS refunded
      FROM dbo.refund_allocations ra JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id
       AND pr.status='SUCCEEDED' WHERE ra.payment_allocation_id=pa.payment_allocation_id) r
    WHERE pa.invoice_id=@invoice_id ORDER BY pa.payment_allocation_id;

    SELECT CONVERT(varchar(36),pr.public_id) AS publicId,
           CONVERT(varchar(36),ra.public_id) AS allocationPublicId,
           CONVERT(varchar(36),pa.public_id) AS paymentAllocationPublicId,
           pr.refund_number AS number,CONVERT(varchar(30),ra.refunded_amount) AS amount,
           pr.refund_method AS method,pr.status,pr.reason,pr.refunded_at_utc AS refundedAtUtc
    FROM dbo.refund_allocations ra JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id
    JOIN dbo.payment_allocations pa ON pa.payment_allocation_id=ra.payment_allocation_id
    WHERE pa.invoice_id=@invoice_id ORDER BY pr.refunded_at_utc,pr.payment_refund_id;
END;
GO
