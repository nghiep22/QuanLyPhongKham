import { useState, type ComponentPropsWithRef } from 'react'
import './password-input.css'

export function PasswordInput(props: Omit<ComponentPropsWithRef<'input'>, 'type'>) {
  const [visible, setVisible] = useState(false)
  return <span className="password-input-wrap">
    <input {...props} type={visible ? 'text' : 'password'} />
    <button className="password-visibility" type="button" aria-label={visible ? 'Ẩn mật khẩu' : 'Hiện mật khẩu'}
      aria-pressed={visible} title={visible ? 'Ẩn mật khẩu' : 'Hiện mật khẩu'}
      onClick={() => setVisible((value) => !value)}>
      <svg viewBox="0 0 24 24" fill="none" aria-hidden="true" width="20" height="20">
        <path d="M2.5 12s3.4-5 9.5-5 9.5 5 9.5 5-3.4 5-9.5 5-9.5-5Z"
          stroke="currentColor" strokeWidth="1.7" strokeLinejoin="round" />
        <circle cx="12" cy="12" r="2.6" stroke="currentColor" strokeWidth="1.7" />
        {!visible && <path d="M4 20 20 4" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" />}
      </svg>
    </button>
  </span>
}
