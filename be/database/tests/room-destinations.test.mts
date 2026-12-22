import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { closeSqlPool, getSqlPool } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

const source = readFileSync(new URL('./pharmacy-fefo.test.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const start = source.indexOf('    BEGIN TRANSACTION;');
const end = source.indexOf('    DECLARE @medicine_public_id', start);
assert.ok(start >= 0 && end > start);
const fixture = source.slice(start, end);
const setup = `
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
DECLARE @lab_room bigint,@lab_room_public uniqueidentifier,@lab_room2 bigint,@lab_room2_public uniqueidentifier,
 @lab_code1 varchar(30)=CONCAT('L1',LEFT(@suffix,20)),@lab_code2 varchar(30)=CONCAT('L2',LEFT(@suffix,20));
EXEC dbo.sp_create_room @actor_user_id=@admin_id,@branch_id=@branch_id,@room_code=@lab_code1,@room_name=N'LAB A',
 @room_type='LAB',@floor_no=2,@location_description=N'Khu B · rẽ trái',@room_id=@lab_room OUTPUT;
EXEC dbo.sp_create_room @actor_user_id=@admin_id,@branch_id=@branch_id,@room_code=@lab_code2,@room_name=N'LAB B',
 @room_type='LAB',@floor_no=3,@location_description=N'Khu C',@room_id=@lab_room2 OUTPUT;
SELECT @lab_room_public=public_id FROM dbo.rooms WHERE room_id=@lab_room;
SELECT @lab_room2_public=public_id FROM dbo.rooms WHERE room_id=@lab_room2;
`;
const scenarios = [
  { name: 'wrong room type rejected', expected: 53630, sql: 'EXEC dbo.sp_set_service_default_room @admin_id,@branch_id,@lab_id,@room_public_id;' },
  { name: 'other branch room rejected', expected: 53630, sql: `DECLARE @other uniqueidentifier=(SELECT TOP(1) public_id FROM dbo.rooms WHERE branch_id<>@branch_id AND is_active=1);
    IF @other IS NULL THROW 55999,N'Missing second branch fixture.',1;
    EXEC dbo.sp_set_service_default_room @admin_id,@branch_id,@lab_id,@other;` },
  { name: 'inactive room rejected', expected: 53630, sql: 'UPDATE dbo.rooms SET is_active=0 WHERE room_id=@lab_room; EXEC dbo.sp_set_service_default_room @admin_id,@branch_id,@lab_id,@lab_room_public;' },
  { name: 'snapshot survives default and location changes', expected: 0, sql: `
    EXEC dbo.sp_set_service_default_room @admin_id,@branch_id,@lab_id,@lab_room_public;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
    DECLARE @order_id bigint;
    EXEC dbo.sp_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,@service_id=@lab_id,
      @quantity=1,@encounter_service_id=@order_id OUTPUT;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_set_service_default_room @admin_id,@branch_id,@lab_id,@lab_room2_public;
    UPDATE dbo.rooms SET location_description=N'New location' WHERE room_id=@lab_room;
    IF NOT EXISTS(SELECT 1 FROM dbo.encounter_services WHERE encounter_service_id=@order_id AND destination_room_id=@lab_room
      AND destination_room_name_snapshot=N'LAB A' AND destination_location_snapshot=N'Tầng 2 · Khu B · rẽ trái')
      THROW 55998,N'Order destination snapshot lost.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.fn_service_default_room(@branch_id,@lab_id) WHERE room_id=@lab_room2)
      THROW 55998,N'New default not applied.',1;` },
  { name: 'unavailable configured room blocks order', expected: 53281, sql: `
    EXEC dbo.sp_set_service_default_room @admin_id,@branch_id,@lab_id,@lab_room_public;
    UPDATE dbo.rooms SET is_active=0 WHERE room_id=@lab_room;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
    DECLARE @order_id bigint;
    EXEC dbo.sp_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,@service_id=@lab_id,
      @quantity=1,@encounter_service_id=@order_id OUTPUT;` },
  { name: 'reception routes only to configured default', expected: 0, sql: `
    INSERT dbo.room_service_assignments(room_id,service_id) VALUES(@room_id,@consult_id);
    INSERT dbo.room_doctor_coverage(room_id,doctor_id) VALUES(@room_id,@doctor_id);
    DECLARE @alt bigint,@alt_public uniqueidentifier,@alt_code varchar(30)=CONCAT('ALT',LEFT(@suffix,20));
    EXEC dbo.sp_create_room @actor_user_id=@admin_id,@branch_id=@branch_id,@room_code=@alt_code,@room_name=N'Empty alternate',
      @room_type='CONSULTATION',@room_id=@alt OUTPUT;
    INSERT dbo.room_service_assignments(room_id,service_id) VALUES(@alt,@consult_id);
    INSERT dbo.room_doctor_coverage(room_id,doctor_id) VALUES(@alt,@doctor_id);
    EXEC dbo.sp_set_service_default_room @admin_id,@branch_id,@consult_id,@room_public_id;
    IF (SELECT COUNT(*) FROM dbo.fn_walk_in_room_routes(@branch_id,@business_date) WHERE service_id=@consult_id)<>1
      OR NOT EXISTS(SELECT 1 FROM dbo.fn_walk_in_room_routes(@branch_id,@business_date) WHERE service_id=@consult_id AND room_id=@room_id AND pendingCount=1)
      THROW 55998,N'Reception picked another room by queue size.',1;` },
  { name: 'floor labels include ground and basement', expected: 0, sql: `
    IF dbo.fn_room_location(0,N'Khu A')<>N'Tầng trệt · Khu A' OR dbo.fn_room_location(-1,N'Khu B')<>N'Tầng hầm 1 · Khu B'
      OR dbo.fn_room_location(NULL,NULL) IS NOT NULL THROW 55998,N'Location formatting incorrect.',1;` },
];
const pool = await getSqlPool();
try {
  for (const scenario of scenarios) {
    const result = await pool.request().batch(`SET NOCOUNT ON; SET XACT_ABORT ON; SET QUOTED_IDENTIFIER ON;
      BEGIN TRY ${fixture} ${setup} ${scenario.sql}
        IF XACT_STATE()<>0 ROLLBACK; SELECT 0 AS error;
      END TRY BEGIN CATCH
        DECLARE @error int=ERROR_NUMBER(); IF XACT_STATE()<>0 ROLLBACK; SELECT @error AS error,ERROR_MESSAGE() AS message;
      END CATCH;`);
    const outcome = result.recordsets.at(-1)?.[0];
    assert.equal(outcome?.error, scenario.expected, `${scenario.name}: ${JSON.stringify(outcome)}`);
    console.log(`PASS ${scenario.name}`);
  }
} finally { await closeSqlPool(); }
