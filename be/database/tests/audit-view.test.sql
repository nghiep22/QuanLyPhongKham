SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM sys.database_permissions dp
        WHERE dp.grantee_principal_id=DATABASE_PRINCIPAL_ID(N'clinic_api_executor')
          AND dp.major_id=OBJECT_ID(N'dbo.sp_clinic_audit_branches')
          AND dp.permission_name='EXECUTE' AND dp.state IN ('G','W'))
       OR NOT EXISTS (SELECT 1 FROM sys.database_permissions dp
        WHERE dp.grantee_principal_id=DATABASE_PRINCIPAL_ID(N'clinic_api_executor')
          AND dp.major_id=OBJECT_ID(N'dbo.sp_clinic_list_audit_events')
          AND dp.permission_name='EXECUTE' AND dp.state IN ('G','W'))
        THROW 55900,N'clinic_api_executor thiếu quyền đọc nhật ký qua procedure.',1;

    BEGIN TRANSACTION;
    DECLARE @suffix varchar(36)=CONVERT(varchar(36),NEWID());
    INSERT dbo.branches(branch_code,branch_name,address_line,timezone_name)
    VALUES(CONCAT('AV',LEFT(@suffix,16)),N'Chi nhánh audit test',N'Địa chỉ kiểm thử',N'SE Asia Standard Time');
    DECLARE @branch_id bigint=SCOPE_IDENTITY(),@branch_public_id uniqueidentifier;
    SELECT @branch_public_id=public_id FROM dbo.branches WHERE branch_id=@branch_id;

    INSERT dbo.users(username,password_hash,display_name,status)
    VALUES(CONCAT(N'audit-admin-',@suffix),REPLICATE('x',60),N'Audit Admin','ACTIVE');
    DECLARE @admin_id bigint=SCOPE_IDENTITY();
    INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
    SELECT @admin_id,role_id,NULL,@admin_id FROM dbo.roles WHERE role_code='ADMIN';

    INSERT dbo.users(username,password_hash,display_name,status)
    VALUES(CONCAT(N'audit-reception-',@suffix),REPLICATE('x',60),N'Audit Reception','ACTIVE');
    DECLARE @reception_id bigint=SCOPE_IDENTITY();
    INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
    SELECT @reception_id,role_id,@branch_id,@admin_id FROM dbo.roles WHERE role_code='RECEPTIONIST';
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    EXEC dbo.sp_write_audit @actor_user_id=@admin_id,@branch_id=@branch_id,
      @action_code='QUEUE_TICKET_CALLED',@entity_type='QUEUE_TICKET',
      @entity_id='audit-test-ticket',@new_values_json=N'{"reason":"private"}';

    EXEC dbo.sp_clinic_audit_branches @actor_user_id=@admin_id;
    EXEC dbo.sp_clinic_list_audit_events @actor_user_id=@admin_id,
      @branch_public_id=@branch_public_id,@from_date=@business_date,@to_date=@business_date,
      @action_code='QUEUE_TICKET_CALLED',@page=1,@page_size=50;

    DECLARE @denied int=NULL;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@reception_id;
    BEGIN TRY
        EXEC dbo.sp_clinic_list_audit_events @actor_user_id=@reception_id,
          @branch_public_id=@branch_public_id,@from_date=@business_date,@to_date=@business_date;
        SET @denied=0;
    END TRY BEGIN CATCH SET @denied=ERROR_NUMBER(); END CATCH;
    IF @denied<>51002 THROW 55901,N'Nhân viên không có AUDIT_VIEW vẫn đọc được nhật ký.',1;

    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
    SELECT 'PASS' AS audit_view_test;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
    THROW;
END CATCH;
