USE PrivateClinicManagement;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_public_queue_board
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),public_id) AS publicId,branch_name AS name,@business_date AS businessDate
    FROM dbo.branches WHERE branch_id=@branch_id;

    SELECT TOP (12) board.displayNumber,board.status,board.roomName,board.calledAtUtc,board.stage
    FROM
    (
        SELECT qt.display_number AS displayNumber,qt.status,r.room_name AS roomName,
               qt.called_at_utc AS calledAtUtc,CONVERT(varchar(12),'EXAM') AS stage,qt.queue_number AS sortNumber
        FROM dbo.queue_tickets qt
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id
        LEFT JOIN dbo.rooms r ON r.room_id=e.room_id AND r.branch_id=@branch_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN'
          AND qt.status IN ('CALLED','SERVING') AND qt.called_at_utc IS NOT NULL
        UNION ALL
        SELECT ra.display_number,CONVERT(varchar(20),'CALLED'),CONVERT(nvarchar(150),N'Quầy đăng ký'),
               ra.called_at_utc,CONVERT(varchar(12),'RECEPTION'),ra.queue_number
        FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND ra.status='CALLED'
    ) board
    ORDER BY board.calledAtUtc DESC,board.sortNumber DESC;
END;
GO
