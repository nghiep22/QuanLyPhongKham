-- Return only the last four identity characters for early reception validation.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_search_reception_patients
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @query nvarchar(100)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
    IF LEN(LTRIM(RTRIM(COALESCE(@query,N''))))<2 THROW 53751,N'Từ khóa tìm bệnh nhân phải có ít nhất 2 ký tự.',1;
    SELECT TOP(30) CONVERT(varchar(36),public_id) AS publicId,patient_code AS code,full_name AS fullName,
           date_of_birth AS dateOfBirth,gender,phone,RIGHT(national_id_normalized,4) AS nationalIdLast4
    FROM dbo.patients
    WHERE registration_branch_id=@branch_id AND status='ACTIVE'
      AND (patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%' OR full_name LIKE N'%'+@query+N'%'
           OR phone_normalized LIKE '%'+REPLACE(REPLACE(REPLACE(CONVERT(varchar(100),@query),' ',''),'-',''),'.','')+'%'
           OR national_id_normalized=REPLACE(REPLACE(CONVERT(varchar(30),@query),' ',''),'-',''))
    ORDER BY full_name,patient_id;
END;
GO
