import { useEffect, useRef, useState } from 'react'
import { Link, useLocation, useNavigate } from 'react-router-dom'
import { useAuth } from './auth'
import { fullAddress, useBranches } from './pages/catalog'
import { Icon } from './ui-icon'

const siteNav = [
  { to: '/', label: 'Trang chủ' },
  { to: '/explore?view=services', label: 'Dịch vụ' },
  { to: '/explore?view=doctors', label: 'Đội ngũ bác sĩ' },
  { to: '/explore?view=specialties', label: 'Chuyên khoa' },
  { to: '/#ve-an-tam', label: 'Về An Tâm' },
  { to: '/news', label: 'Tin tức & cẩm nang' },
  { to: '/#lien-he', label: 'Liên hệ' },
]

export function Brand() {
  return <Link className="clinic-brand" to="/" aria-label="Phòng khám An Tâm · Trang chủ">
    <span className="clinic-brand-mark"><Icon name="cross" size={29} /></span>
    <span><strong>An Tâm</strong><small>PHÒNG KHÁM TƯ NHÂN</small></span>
  </Link>
}

export function SiteHeader() {
  const { user, logout } = useAuth()
  const location = useLocation()
  const navigate = useNavigate()
  const [menuOpen, setMenuOpen] = useState(false)
  const searchPanel = useRef<HTMLDetailsElement>(null)
  const patientPanel = useRef<HTMLDetailsElement>(null)

  useEffect(() => {
    setMenuOpen(false)
    if (searchPanel.current) searchPanel.current.open = false
    if (patientPanel.current) patientPanel.current.open = false
  }, [location.key])

  function isCurrent(to: string) {
    if (to.includes('#')) return location.pathname === '/' && to === `/${location.hash}`
    if (to.startsWith('/explore?')) {
      const view = to.split('=')[1]
      return location.pathname === `/explore/${view}` || location.pathname.startsWith(`/explore/${view}/`)
        || (location.pathname === '/explore' && (new URLSearchParams(location.search).get('view') ?? 'services') === view)
    }
    return to === '/' ? location.pathname === '/' && !location.hash : location.pathname.startsWith(to)
  }

  return <header id="top" className="clinic-header">
    <div className="clinic-wrap clinic-masthead">
      <Brand />
      <div className="clinic-header-actions">
        <details className="clinic-header-popover" ref={searchPanel} onToggle={(event) => {
          if (event.currentTarget.open) event.currentTarget.querySelector('input')?.focus()
        }} onKeyDown={(event) => {
          if (event.key === 'Escape' && event.currentTarget.open) {
            event.currentTarget.open = false
            event.currentTarget.querySelector('summary')?.focus()
          }
        }}>
          <summary className="clinic-icon-button" aria-label="Tìm dịch vụ"><Icon name="search" size={22} /></summary>
          <form className="clinic-search-popover" role="search" onSubmit={(event) => {
            event.preventDefault()
            const query = String(new FormData(event.currentTarget).get('q') ?? '').trim()
            const params = new URLSearchParams({ view: 'services' })
            if (query) params.set('q', query)
            navigate(`/explore?${params}`)
          }}>
            <input type="search" name="q" aria-label="Tên hoặc mã dịch vụ" placeholder="Tên hoặc mã dịch vụ" />
            <button className="clinic-btn" type="submit">Tìm</button>
          </form>
        </details>
        {user ? <details className="clinic-header-popover" ref={patientPanel}>
          <summary className="clinic-auth-link" aria-label="Cổng bệnh nhân"><Icon name="user" size={20} /><span>{user.displayName}</span></summary>
          <div className="clinic-patient-menu">
            <Link to="/booking">Lịch khám</Link><Link to="/profiles">Hồ sơ người thân</Link>
            <Link to="/records">Kết quả khám</Link><Link to="/account">Tài khoản</Link>
            <button type="button" onClick={() => {
              if (patientPanel.current) patientPanel.current.open = false
              void logout()
            }}>Đăng xuất</button>
          </div>
        </details> : <Link to="/login" className="clinic-auth-link clinic-login"><Icon name="user" size={19} /><span>Đăng nhập</span></Link>}
        <Link to="/booking" className="clinic-btn clinic-header-book"><Icon name="calendar" size={19} />Đặt lịch khám</Link>
        <button type="button" className="clinic-icon-button clinic-menu-toggle" aria-controls="clinic-navigation"
          aria-expanded={menuOpen} aria-label={menuOpen ? 'Đóng menu' : 'Mở menu'} onClick={() => setMenuOpen(!menuOpen)}>
          <Icon name={menuOpen ? 'close' : 'menu'} size={24} />
        </button>
      </div>
    </div>
    <div className={`clinic-nav-band${menuOpen ? ' is-open' : ''}`}>
      <nav id="clinic-navigation" className="clinic-wrap clinic-nav" aria-label="Điều hướng chính">
        {siteNav.map(({ to, label }) => <Link key={to} to={to} aria-current={isCurrent(to) ? 'page' : undefined}>{label}</Link>)}
        {!user && <Link className="clinic-mobile-account" to="/login">Đăng nhập</Link>}
        {!user && <Link className="clinic-mobile-account" to="/register">Đăng ký</Link>}
      </nav>
    </div>
  </header>
}

export function SiteFooter() {
  const branches = useBranches()

  return <footer className="clinic-footer" id="lien-he">
    <div className="clinic-wrap">
      <div className="clinic-footer-grid">
        <div className="clinic-footer-brand"><Brand /><p>Tra cứu dịch vụ, đặt lịch khám và theo dõi hồ sơ sức khỏe của bạn tại An Tâm.</p>
          <Link className="clinic-btn clinic-btn-white" to="/booking">Đặt lịch khám</Link>
        </div>
        <div className="clinic-footer-links"><h2>Khám phá</h2><Link to="/explore?view=services">Dịch vụ & bảng giá</Link>
          <Link to="/explore?view=doctors">Đội ngũ bác sĩ</Link><Link to="/explore?view=specialties">Chuyên khoa</Link>
          <Link to="/news">Tin tức & cẩm nang</Link>
        </div>
        <div className="clinic-footer-links"><h2>Cổng bệnh nhân</h2><Link to="/login">Đăng nhập</Link><Link to="/register">Đăng ký</Link>
          <Link to="/profiles">Hồ sơ người thân</Link><Link to="/records">Kết quả khám</Link>
        </div>
        <div className="clinic-footer-links clinic-footer-contact">
          <h2>Liên hệ</h2>
          {branches.data?.slice(0, 3).map((branch) => <div className="clinic-contact-branch" key={branch.publicId}>
            <Icon name="pin" size={17} /><div><Link to={`/explore/branches/${branch.publicId}`}>{branch.name}</Link>
              {fullAddress(branch) && <p>{fullAddress(branch)}</p>}
              {branch.phone && <a className="clinic-contact-phone" href={`tel:${branch.phone.replace(/[^+\d]/g, '')}`}>
                <Icon name="phone" size={15} />{branch.phone}</a>}
            </div>
          </div>)}
          <Link to="/explore?view=branches">Xem tất cả chi nhánh</Link>
        </div>
      </div>
      <div className="clinic-footer-bottom"><span>© {new Date().getFullYear()} Phòng khám An Tâm</span><a href="#top">Lên đầu trang ↑</a></div>
    </div>
  </footer>
}
