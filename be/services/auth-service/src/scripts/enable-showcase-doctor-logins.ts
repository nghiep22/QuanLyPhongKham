import argon2 from 'argon2';
import { z } from 'zod';
import { env } from '../config.js';
import { closeSqlPool, getSqlPool, sql } from '../infrastructure/database/sql-database.js';

const password = z.string().min(12).max(200)
  .parse(process.env.DEMO_ACCOUNT_PASSWORD ?? 'ClinicDemo@2026!');

if (env.NODE_ENV !== 'development' || env.SQL_DATABASE !== 'PrivateClinicManagement') {
  throw new Error('Chỉ cấp mật khẩu cho bác sĩ mẫu trong database development.');
}

const usernames = ['d26.doctor.08', 'd26.doctor.30'] as const;

try {
  const pool = await getSqlPool();
  const hash = await argon2.hash(password, {
    type: argon2.argon2id,
    memoryCost: 19_456,
    timeCost: 2,
    parallelism: 1,
  });
  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    const request = transaction.request();
    request.input('username1', sql.NVarChar(80), usernames[0]);
    request.input('username2', sql.NVarChar(80), usernames[1]);
    request.input('hash', sql.VarChar(255), hash);
    const result = await request.query<{ username: string }>(`
      IF DB_NAME() <> N'PrivateClinicManagement'
          THROW 54130, N'Không phải database development của phòng khám.', 1;
      DECLARE @targets TABLE(user_id bigint PRIMARY KEY, username nvarchar(80));
      INSERT @targets(user_id,username)
      SELECT u.user_id,u.username
      FROM dbo.users u WITH (UPDLOCK,HOLDLOCK)
      JOIN dbo.employees e ON e.user_id=u.user_id AND e.is_active=1
      JOIN dbo.doctors d ON d.employee_id=e.employee_id AND d.is_active=1
      JOIN dbo.user_roles ur ON ur.user_id=u.user_id AND ur.is_active=1
      JOIN dbo.roles r ON r.role_id=ur.role_id AND r.role_code='DOCTOR'
      WHERE (u.username_normalized=@username1 AND e.employee_code='D26-EMP-08'
          OR u.username_normalized=@username2 AND e.employee_code='D26-EMP-30')
        AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL;
      IF (SELECT COUNT(*) FROM @targets) <> 2
          THROW 54131, N'Thiếu một trong hai tài khoản bác sĩ mẫu đang hoạt động.', 1;
      UPDATE u SET password_hash=@hash,password_changed_utc=SYSUTCDATETIME(),
          failed_login_count=0,locked_until_utc=NULL,token_version=token_version+1,
          updated_at_utc=SYSUTCDATETIME()
      FROM dbo.users u JOIN @targets t ON t.user_id=u.user_id;
      SELECT username FROM @targets ORDER BY username;
    `);
    await transaction.commit();
    process.stdout.write(`Đã cấp mật khẩu thử nghiệm cho ${result.recordset.map((row) => row.username).join(', ')}.\n`);
    process.stdout.write(process.env.DEMO_ACCOUNT_PASSWORD
      ? 'Mật khẩu: giá trị DEMO_ACCOUNT_PASSWORD đã cung cấp.\n'
      : 'Mật khẩu: ClinicDemo@2026!\n');
  } catch (cause) {
    await transaction.rollback();
    throw cause;
  }
} finally {
  await closeSqlPool();
}
