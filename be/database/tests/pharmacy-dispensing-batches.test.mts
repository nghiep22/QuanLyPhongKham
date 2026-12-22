import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { closeSqlPool, getSqlPool } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

const source = readFileSync(new URL('./pharmacy-fefo.test.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const start = source.indexOf('    BEGIN TRANSACTION;');
const end = source.indexOf('    DECLARE @fefo_error', start);
assert.ok(start >= 0 && end > start, 'FEFO fixture includes an open dispensing session');

const pool = await getSqlPool();
try {
  const result = await pool.request().query(`
    SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
    SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET CONCAT_NULL_YIELDS_NULL ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;
    BEGIN TRY
      ${source.slice(start, end)}
      IF NOT EXISTS (SELECT 1 FROM sys.database_permissions WHERE major_id=OBJECT_ID(N'dbo.sp_clinic_list_dispensing_batches')
        AND grantee_principal_id=DATABASE_PRINCIPAL_ID(N'clinic_api_executor') AND permission_name='EXECUTE' AND state IN ('G','W'))
        THROW 55995,N'Clinic API thiếu quyền đọc lô theo phiên cấp.',1;

      DECLARE @qa_other_med uniqueidentifier,@qa_other_code varchar(30)=CONCAT('PL',LEFT(@suffix,20));
      EXEC dbo.sp_clinic_create_medicine @actor_user_id=@admin_id,@code=@qa_other_code,
        @generic_name=N'Thuốc khác trong tổng quan',@active_ingredient=N'testcycline',@strength=N'100 mg',
        @dosage_form=N'Viên',@route=N'Uống',@base_unit=N'viên',@sale_price=2000,
        @medicine_public_id=@qa_other_med OUTPUT;
      DECLARE @qa_other_med_id bigint=(SELECT medicine_id FROM dbo.medicines WHERE public_id=@qa_other_med),
        @qa_med_id bigint=(SELECT medicine_id FROM dbo.medicines WHERE public_id=@medicine_public_id),
        @qa_location_id bigint=(SELECT inventory_location_id FROM dbo.inventory_locations WHERE public_id=@location_public_id),
        @qa_other_location_id bigint,@qa_other_branch_id bigint;
      INSERT dbo.inventory_locations(branch_id,location_code,location_name,location_type,is_dispensing)
      VALUES(@branch_id,CONCAT('QA',LEFT(@suffix,20)),N'Quầy khác kiểm thử','PHARMACY',1);
      SET @qa_other_location_id=SCOPE_IDENTITY();
      INSERT dbo.branches(branch_code,branch_name,address_line)
      VALUES(CONCAT('QA',LEFT(@suffix,16)),N'Chi nhánh khác kiểm thử',N'Địa chỉ kiểm thử');
      SET @qa_other_branch_id=SCOPE_IDENTITY();
      INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
      SELECT @doctor_user_id,role_id,@qa_other_branch_id,@admin_id FROM dbo.roles WHERE role_code='PHARMACIST';

      -- Push the two target lots beyond the branch workspace's 500-row limit.
      WITH digits AS (SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) AS d(n))
      INSERT dbo.medicine_batches(medicine_id,batch_number,expiry_date,purchase_price,sale_price,origin_branch_id)
      SELECT @qa_other_med_id,CONCAT(N'QA-DECOY-',100*a.n+10*b.n+c.n),DATEADD(DAY,1,@business_date),1000,2000,@branch_id
      FROM digits a CROSS JOIN digits b CROSS JOIN digits c WHERE 100*a.n+10*b.n+c.n<501;

      DECLARE @qa_extra TABLE(batchId bigint,batchNumber nvarchar(80),publicId uniqueidentifier);
      INSERT dbo.medicine_batches(medicine_id,batch_number,expiry_date,purchase_price,sale_price,origin_branch_id,status)
      OUTPUT inserted.medicine_batch_id,inserted.batch_number,inserted.public_id INTO @qa_extra
      VALUES(@qa_med_id,N'QA-TIED',@old_expiry,1000,2000,@branch_id,'AVAILABLE'),
        (@qa_med_id,N'QA-TODAY',@business_date,1000,2000,@branch_id,'AVAILABLE'),
        (@qa_med_id,N'QA-HELD',DATEADD(DAY,1,@business_date),1000,2000,@branch_id,'QUARANTINED'),
        (@qa_med_id,N'QA-RESERVED',DATEADD(DAY,1,@business_date),1000,2000,@branch_id,'AVAILABLE'),
        (@qa_med_id,N'QA-OTHER-COUNTER',DATEADD(DAY,1,@business_date),1000,2000,@branch_id,'AVAILABLE');
      INSERT dbo.inventory_balances(inventory_location_id,medicine_batch_id,quantity_on_hand,quantity_reserved)
      SELECT CASE WHEN batchNumber=N'QA-OTHER-COUNTER' THEN @qa_other_location_id ELSE @qa_location_id END,
        batchId,2,CASE WHEN batchNumber=N'QA-RESERVED' THEN 2 ELSE 0 END FROM @qa_extra;

      EXEC dbo.sp_clinic_pharmacy_workspace @actor_user_id=@admin_id,@branch_public_id=@branch_public_id;
      EXEC dbo.sp_clinic_list_dispensing_batches @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
        @prescription_item_public_id=@item_public_id;
      SELECT CONVERT(varchar(36),@old_public_id) AS oldId,CONVERT(varchar(36),@new_public_id) AS laterId,
        (SELECT CONVERT(varchar(36),publicId) FROM @qa_extra WHERE batchNumber=N'QA-TIED') AS tiedId,
        CONVERT(varchar(36),@location_public_id) AS locationId,CONVERT(varchar(36),@medicine_public_id) AS medicineId;

      SET XACT_ABORT OFF;
      DECLARE @qa_forbidden int=0,@qa_wrong_line int=0,@qa_missing_id uniqueidentifier=NEWID();
      EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
      BEGIN TRY
        EXEC dbo.sp_clinic_list_dispensing_batches @actor_user_id=@doctor_user_id,@dispensation_public_id=@dispensation_public_id,
          @prescription_item_public_id=@item_public_id;
      END TRY BEGIN CATCH SET @qa_forbidden=ERROR_NUMBER(); END CATCH;
      EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
      BEGIN TRY
        EXEC dbo.sp_clinic_list_dispensing_batches @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
          @prescription_item_public_id=@qa_missing_id;
      END TRY BEGIN CATCH SET @qa_wrong_line=ERROR_NUMBER(); END CATCH;
      SELECT @qa_forbidden AS forbidden,@qa_wrong_line AS wrongLine;
      ROLLBACK TRANSACTION;
      EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
      EXEC sys.sp_set_session_context @key=N'branch_id',@value=NULL;
      EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
    END TRY BEGIN CATCH
      IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
      THROW;
    END CATCH;
  `);
  const sets = result.recordsets as unknown as Array<Record<string, string | number | Date>[]>;
  const workspaceLots = sets.find((rows) => rows.length === 500 && rows[0]?.batchNumber);
  const lots = sets.at(-3);
  const ids = sets.at(-2)?.[0];
  assert.ok(workspaceLots && lots && ids);
  assert.equal(workspaceLots.length, 500);
  assert.equal(workspaceLots.some((lot) => lot.publicId === ids.oldId), false);
  assert.deepEqual(lots.map((lot) => lot.publicId), [ids.oldId, ids.tiedId, ids.laterId]);
  assert.ok(lots.every((lot) => lot.locationPublicId === ids.locationId && lot.medicinePublicId === ids.medicineId && lot.availableQuantity === '2.000'));
  assert.deepEqual(sets.at(-1)?.[0], { forbidden: 51002, wrongLine: 53914 });
  console.log('PASS scoped FEFO batches beyond the workspace limit, ordered ties and cross-branch denial');
} finally {
  await closeSqlPool();
}
