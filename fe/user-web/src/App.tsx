import { useEffect } from 'react'
import { Link, Navigate, Outlet, Route, Routes, useLocation } from 'react-router-dom'
import { useAuth } from './auth'
import { AuthPage, RegisterPage, ForgotPage, ResetPage, SecurityPage } from './pages/auth-pages'
import { ExplorePage } from './pages/explore-page'
import { BranchDetailPage, DoctorDetailPage, ServiceDetailPage, SpecialtyDetailPage } from './pages/explore-details'
import { BookingPage } from './pages/booking-page'
import { ProfilesPage } from './pages/profiles-page'
import { RecordsPage } from './pages/records-page'
import { AccountPage } from './pages/account-page'
import { NewsArticlePage, NewsPage } from './pages/news-page'
import { newsArticles } from './pages/news-data'
import { HomePage } from './pages/home-page'
import { SiteFooter, SiteHeader } from './site-layout'

function Shell() {
  const { pathname, hash } = useLocation()
  useEffect(() => {
    if (!hash) {
      window.scrollTo({ top: 0, behavior: 'instant' })
      return
    }
    document.getElementById(hash.slice(1))?.scrollIntoView()
  }, [pathname, hash])

  useEffect(() => {
    const titles: Record<string, string> = {
      '/': 'Trang chủ', '/explore': 'Khám phá', '/news': 'Tin tức & cẩm nang',
      '/booking': 'Đặt lịch khám', '/profiles': 'Hồ sơ người thân', '/records': 'Kết quả khám',
      '/account': 'Tài khoản', '/security': 'Bảo mật tài khoản', '/login': 'Đăng nhập',
      '/register': 'Đăng ký', '/forgot-password': 'Quên mật khẩu', '/reset-password': 'Đặt lại mật khẩu',
    }
    const article = pathname.startsWith('/news/') ? newsArticles.find((item) => `/news/${item.slug}` === pathname) : undefined
    const title = article?.title ?? titles[pathname] ?? (pathname.startsWith('/news/') ? 'Không tìm thấy bài viết'
      : pathname.startsWith('/explore/') ? 'Chi tiết khám phá' : 'Không tìm thấy trang')
    document.title = `${title} · Phòng khám An Tâm`
  }, [pathname])
  return <><SiteHeader /><Outlet /><SiteFooter /></>
}
function Protected() {
  const { user, restoring } = useAuth()
  const location = useLocation()
  if (restoring) return <div className="container state">Đang khôi phục phiên đăng nhập…</div>
  return user ? <Outlet /> : <Navigate to="/login" replace state={{ from: `${location.pathname}${location.search}` }} />
}

function NotFoundPage() {
  return <main className="container page not-found-page"><span className="eyebrow">ĐƯỜNG DẪN KHÔNG KHẢ DỤNG</span>
    <h1>Không tìm thấy trang này</h1><p>Trang có thể đã chuyển địa chỉ. Hãy về trang chủ hoặc khám phá các dịch vụ hiện có.</p>
    <div className="not-found-actions"><Link className="button" to="/">Về trang chủ</Link>
      <Link className="button button-ghost" to="/explore">Khám phá dịch vụ</Link></div></main>
}

export function App() { return <Routes><Route element={<Shell />}>
  <Route path="/" element={<HomePage />} /><Route path="/explore" element={<ExplorePage />} />
  <Route path="/news" element={<NewsPage />} /><Route path="/news/:slug" element={<NewsArticlePage />} />
  <Route path="/explore/branches/:branchId" element={<BranchDetailPage />} />
  <Route path="/explore/specialties/:specialtyId" element={<SpecialtyDetailPage />} />
  <Route path="/explore/services/:branchId/:serviceId" element={<ServiceDetailPage />} />
  <Route path="/explore/doctors/:doctorId" element={<DoctorDetailPage />} />
  <Route path="/login" element={<AuthPage />} /><Route path="/register" element={<RegisterPage />} />
  <Route path="/forgot-password" element={<ForgotPage />} /><Route path="/reset-password" element={<ResetPage />} />
  <Route element={<Protected />}><Route path="/booking" element={<BookingPage />} /><Route path="/profiles" element={<ProfilesPage />} />
    <Route path="/records" element={<RecordsPage />} /><Route path="/account" element={<AccountPage />} />
    <Route path="/security" element={<SecurityPage />} /></Route>
  <Route path="*" element={<NotFoundPage />} />
</Route></Routes> }
