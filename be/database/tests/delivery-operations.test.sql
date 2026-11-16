SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM sys.database_permissions dp
        WHERE dp.grantee_principal_id=DATABASE_PRINCIPAL_ID(N'clinic_api_executor')
          AND dp.major_id=OBJECT_ID(N'dbo.sp_clinic_delivery_workspace')
          AND dp.permission_name='EXECUTE' AND dp.state IN ('G','W'))
       OR NOT EXISTS (SELECT 1 FROM sys.database_permissions dp
        WHERE dp.grantee_principal_id=DATABASE_PRINCIPAL_ID(N'clinic_api_executor')
          AND dp.major_id=OBJECT_ID(N'dbo.sp_clinic_retry_outbox_event')
          AND dp.permission_name='EXECUTE' AND dp.state IN ('G','W'))
       OR NOT EXISTS (SELECT 1 FROM sys.database_permissions dp
        WHERE dp.grantee_principal_id=DATABASE_PRINCIPAL_ID(N'clinic_api_executor')
          AND dp.major_id=OBJECT_ID(N'dbo.sp_clinic_retry_notification')
          AND dp.permission_name='EXECUTE' AND dp.state IN ('G','W'))
       OR NOT EXISTS (SELECT 1 FROM sys.database_permissions dp
        WHERE dp.grantee_principal_id=DATABASE_PRINCIPAL_ID(N'clinic_api_executor')
          AND dp.major_id=OBJECT_ID(N'dbo.sp_clinic_resolve_notification')
          AND dp.permission_name='EXECUTE' AND dp.state IN ('G','W'))
        THROW 55910,N'clinic_api_executor thiếu quyền gọi thủ tục xử lý nền.',1;

    BEGIN TRANSACTION;
    DECLARE @suffix varchar(36)=CONVERT(varchar(36),NEWID());
    INSERT dbo.users(username,password_hash,display_name,status)
    VALUES(CONCAT(N'delivery-admin-',@suffix),REPLICATE('x',60),N'Delivery Admin','ACTIVE');
    DECLARE @admin_id bigint=SCOPE_IDENTITY();
    INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
    SELECT @admin_id,role_id,NULL,@admin_id FROM dbo.roles WHERE role_code='ADMIN';
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;

    INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json,attempt_count,dead_lettered_at_utc)
    VALUES('TEST','delivery-regression','TEST_DELIVERY',N'{}',5,SYSUTCDATETIME());
    DECLARE @event_id uniqueidentifier=(SELECT event_id FROM dbo.outbox_events WHERE outbox_event_id=SCOPE_IDENTITY());

    EXEC dbo.sp_clinic_delivery_workspace @actor_user_id=@admin_id,@kind='OUTBOX',@state='DEAD',@page=1,@page_size=25;
    EXEC dbo.sp_clinic_retry_outbox_event @actor_user_id=@admin_id,@event_id=@event_id,
      @reason=N'Đã xác minh hệ thống nhận chưa có sự kiện';
    IF NOT EXISTS (SELECT 1 FROM dbo.outbox_events WHERE event_id=@event_id
        AND attempt_count=0 AND dead_lettered_at_utc IS NULL AND published_at_utc IS NULL)
        THROW 55911,N'Gửi lại không đưa sự kiện vào hàng chờ.',1;
    IF NOT EXISTS (SELECT 1 FROM dbo.audit_logs WHERE action_code='OUTBOX_EVENT_RETRIED'
        AND entity_id=CONVERT(varchar(36),@event_id) AND actor_user_id=@admin_id)
        THROW 55912,N'Gửi lại chưa ghi audit.',1;

    INSERT dbo.notifications(channel,template_code,recipient,body,status,retry_count,dead_lettered_at_utc)
    VALUES('EMAIL','APPOINTMENT_REMINDER',N'test@example.invalid',N'Nội dung kiểm thử',
      'FAILED',5,SYSUTCDATETIME());
    DECLARE @notification_id uniqueidentifier=(SELECT public_id FROM dbo.notifications
      WHERE notification_id=SCOPE_IDENTITY());
    EXEC dbo.sp_clinic_resolve_notification @actor_user_id=@admin_id,
      @notification_id=@notification_id,@reason=N'Đã đối chiếu, không cần gửi lại thông báo';
    IF NOT EXISTS (SELECT 1 FROM dbo.notifications WHERE public_id=@notification_id
        AND status='CANCELLED' AND dead_lettered_at_utc IS NOT NULL AND retry_count=5)
        THROW 55913,N'Đóng thông báo không giữ đúng trạng thái và lịch sử lỗi.',1;
    IF NOT EXISTS (SELECT 1 FROM dbo.audit_logs WHERE action_code='NOTIFICATION_RESOLVED'
        AND entity_id=CONVERT(varchar(36),@notification_id) AND actor_user_id=@admin_id)
        THROW 55914,N'Đóng thông báo chưa ghi audit.',1;

    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
    SELECT 'PASS' AS delivery_operations_test;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
    THROW;
END CATCH;
