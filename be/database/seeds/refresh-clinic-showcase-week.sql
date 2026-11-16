/* Run with sqlcmd -b -f 65001 from the repository root.
   Reset and rebuild the MAIN showcase week atomically. */
SET XACT_ABORT ON;
BEGIN TRANSACTION;
GO
:r .\be\database\seeds\reset-clinic-showcase-schedules.sql
GO
:r .\be\database\seeds\clinic-showcase-data.sql
GO
IF @@TRANCOUNT<>1 THROW 54123, N'Refresh transaction was not preserved.', 1;
COMMIT TRANSACTION;
PRINT N'Đã làm mới lịch mẫu MAIN trong 7 ngày từ hôm nay.';
