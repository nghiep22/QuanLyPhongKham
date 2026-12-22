import { isUpcomingAppointment, patientAppointmentStatus } from '@clinic/patient-appointments'
import type { PublicDoctor, PublicService } from '@clinic/generated-api-types'
import { useQuery } from '@tanstack/react-query'
import { useState, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { api, dateTime, money } from '../api'
import { useAuth } from '../auth'
import { Icon, type IconName } from '../ui-icon'
import { useAppointmentClock } from '../use-appointment-clock'
import { bookingUrl, serviceTypeLabel, useBranches, useDoctors, useServices } from './catalog'
import { healthVideos, newsArticles } from './news-data'
import { DoctorPortrait } from './doctor-portrait'

const shortcuts = [
  { icon: 'calendar', title: 'Đặt lịch khám', text: 'Chọn bác sĩ và giờ khám phù hợp.', to: '/booking' },
  { icon: 'doctor', title: 'Tìm bác sĩ', text: 'Tra cứu theo tên hoặc chuyên khoa.', to: '/explore?view=doctors' },
  { icon: 'records', title: 'Dịch vụ & bảng giá', text: 'Xem chi phí theo từng chi nhánh.', to: '/explore?view=services' },
  { icon: 'pin', title: 'Chi nhánh', text: 'Tìm địa chỉ và thông tin liên hệ.', to: '/explore?view=branches' },
] as const

const overviewLinks = [
  { title: 'Dịch vụ khám', image: 'clinic-services', to: '/explore?view=services' },
  { title: 'Các chuyên khoa', image: 'clinic-consultation', to: '/explore?view=specialties' },
  { title: 'Đặt lịch trực tuyến', image: 'clinic-guidance', to: '/booking' },
  { title: 'Kết quả khám', image: 'clinic-results', to: '/records' },
  { title: 'Hồ sơ người thân', image: 'clinic-family', to: '/profiles' },
]

const moreServiceLinks = [
  { title: 'Dịch vụ tại các chi nhánh', image: 'clinic-branch', to: '/explore?view=branches' },
  ...overviewLinks.slice(1),
]

const serviceImages: Record<PublicService['type'], string[]> = {
  CONSULTATION: ['clinic-services', 'clinic-consultation', 'clinic-family'],
  LAB: ['clinic-results'], IMAGING: ['clinic-results'], PROCEDURE: ['clinic-consultation'],
  VACCINATION: ['clinic-family'], OTHER: ['clinic-explore'],
}

const benefits = [
  { icon: 'doctor', title: 'Chọn bác sĩ phù hợp', text: 'Xem chuyên khoa và chi nhánh làm việc trước khi đặt hẹn.' },
  { icon: 'records', title: 'Xem trước chi phí', text: 'Tra cứu bảng giá và thời lượng của từng dịch vụ.' },
  { icon: 'calendar', title: 'Chủ động giờ khám', text: 'Chọn khung giờ còn trống và theo dõi lịch hẹn trong tài khoản.' },
  { icon: 'shield', title: 'Theo dõi hồ sơ', text: 'Xem kết quả đã công bố cho bạn và người thân được liên kết.' },
] satisfies { icon: IconName; title: string; text: string }[]

function SectionHeading({ id, title, children }: { id: string; title: string; children?: ReactNode }) {
  return <div className="clinic-section-heading"><h2 id={id} className="clinic-section-title">{title}</h2>{children}</div>
}

function FeaturedService({ branchId, service, imageIndex }: { branchId: string; service: PublicService; imageIndex: number }) {
  const images = serviceImages[service.type]
  return <article className="clinic-service-tile">
    <img src={`/images/${images[imageIndex % images.length]}.webp`} alt="" loading="lazy" width={1400} height={933} />
    <div className="clinic-service-caption">
      <small>{service.specialty?.name ?? serviceTypeLabel(service.type)}</small>
      <h3><Link to={`/explore/services/${branchId}/${service.publicId}`}>{service.name}</Link></h3>
      <div className="clinic-service-actions"><strong>{money(service.price.amount)}</strong>
        <Link to={bookingUrl({ branchId, serviceId: service.publicId })} aria-label={`Đặt lịch ${service.name}`}>Đặt lịch</Link>
      </div>
    </div>
  </article>
}

function DoctorCards({ doctors }: { doctors: PublicDoctor[] }) {
  const [page, setPage] = useState(0)
  const ordered = [...doctors].sort((left, right) => Number(Boolean(right.portraitVersion)) - Number(Boolean(left.portraitVersion)))
  const pageCount = Math.ceil(doctors.length / 3)
  const currentPage = Math.min(page, pageCount - 1)

  return <>
    <div className="clinic-doctor-grid" id="clinic-doctor-list">
      {ordered.slice(currentPage * 3, currentPage * 3 + 3).map((doctor) => <article className="clinic-doctor-card" key={doctor.publicId}>
        <DoctorPortrait doctor={doctor} className="clinic-doctor-visual" />
        <div className="clinic-doctor-body">
          <span>{doctor.academicTitle || 'Bác sĩ'}</span>
          <h3><Link to={`/explore/doctors/${doctor.publicId}`}>{doctor.fullName}</Link></h3>
          <p>{doctor.specialties.map((item) => item.name).join(' · ') || 'Đa khoa'}</p>
          <Link className="clinic-doctor-link" to={`/explore/doctors/${doctor.publicId}`} aria-label={`Xem hồ sơ ${doctor.fullName}`}>Xem hồ sơ</Link>
        </div>
      </article>)}
    </div>
    {pageCount > 1 && <div className="clinic-doctor-controls" aria-label="Phân trang bác sĩ">
      <button type="button" className="clinic-icon-button" aria-controls="clinic-doctor-list" aria-label="Bác sĩ trang trước"
        disabled={currentPage === 0} onClick={() => setPage(currentPage - 1)}><Icon name="arrow" size={19} className="clinic-icon-back" /></button>
      <span aria-live="polite">{currentPage + 1} / {pageCount}</span>
      <button type="button" className="clinic-icon-button" aria-controls="clinic-doctor-list" aria-label="Bác sĩ trang sau"
        disabled={currentPage >= pageCount - 1} onClick={() => setPage(currentPage + 1)}><Icon name="arrow" size={19} /></button>
    </div>}
  </>
}

function PatientOverview() {
  const now = useAppointmentClock(true)
  const appointments = useQuery({ queryKey: ['user', 'appointments'], queryFn: async () => (await api.appointments.list()).data })
  const profiles = useQuery({ queryKey: ['user', 'profiles'], queryFn: async () => (await api.patientAccess.get()).data.links })
  const upcoming = appointments.data?.filter((item) => isUpcomingAppointment(patientAppointmentStatus(item, now)))
    .sort((a, b) => Date.parse(a.scheduledStartUtc) - Date.parse(b.scheduledStartUtc))[0]

  return <div className="clinic-wrap clinic-patient-overview">
    <section className="clinic-patient-card" aria-labelledby="clinic-upcoming-title">
      <h2 id="clinic-upcoming-title">Lịch khám của bạn</h2>
      {appointments.isLoading ? <p role="status">Đang tải lịch khám…</p> : appointments.isError ? <p role="alert">Chưa tải được lịch khám.</p>
        : upcoming ? <div className="upcoming"><span className="date-tile"><strong>{upcoming.serviceDateLocal.slice(-2)}</strong>
          <small>THÁNG {Number(upcoming.serviceDateLocal.slice(5, 7))}</small></span><div><strong>{upcoming.service.name}</strong>
          <p>{upcoming.startTimeLocal} · {upcoming.doctor.fullName}</p><small>{upcoming.branch.name} · {dateTime(upcoming.scheduledStartUtc)}</small></div></div>
          : <p>Bạn chưa có lịch khám sắp tới.</p>}
      <Link className="clinic-btn clinic-btn-outline" to="/booking">{upcoming ? 'Xem lịch khám' : 'Đến trang đặt lịch'}</Link>
    </section>
    <section className="clinic-patient-card" aria-labelledby="clinic-profiles-title">
      <h2 id="clinic-profiles-title">Hồ sơ người thân</h2>
      {profiles.isLoading ? <p role="status">Đang tải hồ sơ…</p> : profiles.isError ? <p role="alert">Chưa tải được hồ sơ.</p>
        : profiles.data?.length ? <div className="mini-list">{profiles.data.slice(0, 3).map((link) => <div key={link.publicId}>
          <span className="avatar">{link.patient.fullName.charAt(0)}</span><span><strong>{link.patient.fullName}</strong>
            <small>{link.patient.code} · {link.relationshipType === 'SELF' ? 'Bản thân' : 'Người thân'}</small></span>
        </div>)}</div> : <p>Bạn chưa có hồ sơ liên kết.</p>}
      <Link className="clinic-btn clinic-btn-outline" to="/profiles">Quản lý hồ sơ</Link>
    </section>
  </div>
}

export function HomePage() {
  const { user } = useAuth()
  const branches = useBranches()
  const doctors = useDoctors({})
  const firstBranch = branches.data?.[0]
  const services = useServices(firstBranch?.publicId ?? '')
  const featuredServices = services.data?.slice(0, 5)
  const serviceLinks = featuredServices?.length ? moreServiceLinks.slice(0, 5 - featuredServices.length) : overviewLinks
  const catalogError = branches.isError || services.isError
  const [mainVideo, ...moreVideos] = healthVideos

  return <main className="clinic-home">
    <section className="clinic-hero" aria-labelledby="clinic-hero-title">
      <div className="clinic-wrap clinic-hero-inner">
        <div className="clinic-hero-copy">
          <p className="clinic-kicker">{user ? `Chào ${user.displayName}` : 'PHÒNG KHÁM AN TÂM'}</p>
          <h1 id="clinic-hero-title">Chăm sóc tận tâm,<br /><em>an tâm mỗi ngày.</em></h1>
          <p>Tìm bác sĩ, tra cứu chi phí và đặt lịch khám cho bạn cùng người thân.</p>
          <div className="clinic-hero-actions">
            <Link className="clinic-btn" to="/booking"><Icon name="calendar" size={19} />Đặt lịch khám</Link>
            <Link className="clinic-btn clinic-btn-outline" to="/explore?view=services">Khám phá dịch vụ</Link>
          </div>
        </div>
        <div className="clinic-hero-visual"><img src="/images/an-tam-hero.webp" alt="Ảnh minh họa bác sĩ tư vấn cho bệnh nhân"
          width={1536} height={1024} fetchPriority="high" /></div>
      </div>
    </section>

    <div className="clinic-wrap clinic-shortcuts" aria-label="Truy cập nhanh">
      {shortcuts.map(({ to, icon, title, text }) => <Link className="clinic-shortcut" to={to} key={to}>
        <span className="clinic-shortcut-icon"><Icon name={icon} size={24} /></span>
        <span><strong>{title}</strong><small>{text}</small></span>
      </Link>)}
    </div>

    {user && <PatientOverview />}

    <section className="clinic-wrap clinic-services-section" aria-labelledby="clinic-services-title">
      <div className="clinic-service-grid">
        <div className="clinic-services-intro">
          <h2 className="clinic-section-title" id="clinic-services-title">Dịch vụ nổi bật</h2>
          <p>Khám phá danh mục khám và tra cứu bảng giá tại từng cơ sở của An Tâm.</p>
          {firstBranch && featuredServices?.length ? <p className="clinic-branch-label"><Icon name="pin" size={17} />{firstBranch.name}</p> : null}
          <Link className="clinic-btn clinic-btn-outline" to="/explore?view=services">Xem toàn bộ dịch vụ</Link>
          {catalogError && <p className="clinic-data-note" role="status">Chưa tải được bảng giá. <button type="button" onClick={() => {
            if (branches.isError) void branches.refetch()
            if (services.isError) void services.refetch()
          }}>Thử lại</button></p>}
        </div>
        {firstBranch && featuredServices?.map((service, index) => <FeaturedService key={service.publicId}
          branchId={firstBranch.publicId} service={service} imageIndex={index} />)}
        {serviceLinks.map(({ to, image, title }) => <Link className="clinic-service-tile clinic-service-overview" to={to} key={to}>
          <img src={`/images/${image}.webp`} width={1400} height={933} alt="" loading="lazy" />
          <span className="clinic-service-caption"><strong>{title}</strong><span aria-hidden="true">›</span></span>
        </Link>)}
      </div>
    </section>

    <section className="clinic-about" id="ve-an-tam" aria-labelledby="clinic-about-title">
      <div className="clinic-wrap clinic-about-inner">
        <div className="clinic-about-photo"><img src="/images/clinic-reception.webp" width={1400} height={933} alt="" loading="lazy" />
          <div><Icon name="cross" size={23} /> Về phòng khám An Tâm</div>
        </div>
        <div>
          <h2 className="clinic-section-title" id="clinic-about-title">Từ đặt hẹn đến theo dõi kết quả</h2>
          <div className="clinic-benefit-grid">{benefits.map(({ icon, title, text }) => <div className="clinic-benefit" key={title}>
            <Icon name={icon} size={26} /><h3>{title}</h3><p>{text}</p>
          </div>)}</div>
        </div>
      </div>
    </section>

    <section className="clinic-wrap clinic-doctors-section" id="doi-ngu-bac-si" aria-labelledby="clinic-doctors-title">
      <SectionHeading id="clinic-doctors-title" title="Đội ngũ bác sĩ">
        <Link className="clinic-btn clinic-btn-outline" to="/explore?view=doctors">Xem tất cả bác sĩ</Link>
      </SectionHeading>
      {doctors.data?.length ? <DoctorCards doctors={doctors.data} /> : <div className="clinic-doctors-empty">
        <Icon name="doctor" size={38} />
        {doctors.isLoading ? <p role="status">Đang tải danh sách bác sĩ…</p> : doctors.isError
          ? <p role="status">Chưa tải được danh sách bác sĩ. <button type="button" onClick={() => void doctors.refetch()}>Thử lại</button></p>
          : <p>Danh mục chưa có bác sĩ được công bố.</p>}
      </div>}
    </section>

    <section className="clinic-facilities" aria-labelledby="clinic-facilities-title">
      <div className="clinic-wrap clinic-facilities-inner">
        <div><h2 className="clinic-section-title" id="clinic-facilities-title">Chi nhánh & cơ sở phòng khám</h2>
          <p>Xem địa chỉ, thông tin liên hệ và danh mục dịch vụ của từng chi nhánh trước khi đến khám.</p>
          <Link className="clinic-btn" to="/explore?view=branches"><Icon name="pin" size={19} />Xem các chi nhánh</Link>
        </div>
        <div className="clinic-facilities-photos" aria-hidden="true">
          <img src="/images/clinic-branch.webp" loading="lazy" width={1400} height={933} alt="" />
          <img src="/images/clinic-results.webp" loading="lazy" width={1400} height={933} alt="" />
          <img src="/images/clinic-explore.webp" loading="lazy" width={1400} height={933} alt="" />
        </div>
      </div>
    </section>

    <section className="clinic-wrap clinic-news-section" aria-labelledby="clinic-news-title">
      <SectionHeading id="clinic-news-title" title="Tin tức & cẩm nang">
        <Link className="clinic-btn clinic-btn-outline" to="/news">Xem tất cả bài viết</Link>
      </SectionHeading>
      <div className="clinic-news-grid">{newsArticles.slice(0, 3).map((article) => <article className="clinic-news-card" key={article.slug}>
        <Link to={`/news/${article.slug}`} aria-label={article.title} className="clinic-news-image"><img src={article.image} alt="" loading="lazy" width={1400} height={933} /></Link>
        <div className="clinic-news-body"><p className="clinic-news-meta">{article.category} · {article.readMinutes} phút đọc</p>
          <h3><Link to={`/news/${article.slug}`}>{article.title}</Link></h3><p>{article.excerpt}</p>
          <Link to={`/news/${article.slug}`} className="clinic-text-link" aria-label={`Đọc bài viết ${article.title}`}>Đọc bài viết</Link>
        </div>
      </article>)}</div>
    </section>

    <section className="clinic-videos" aria-labelledby="clinic-videos-title">
      <div className="clinic-wrap">
        <SectionHeading id="clinic-videos-title" title="Video sức khỏe" />
        <div className="clinic-video-grid">
          <a className="clinic-video-feature" href={`https://www.youtube.com/watch?v=${mainVideo.youtubeId}`} target="_blank" rel="noopener noreferrer">
            <div className="clinic-video-art"><img src="/images/clinic-guidance.webp" alt="" loading="lazy" width={1400} height={933} />
              <span className="clinic-play"><Icon name="play" size={24} /></span></div>
            <div className="clinic-video-caption"><small>{mainVideo.publisher} · YouTube</small><h3>{mainVideo.title}</h3><p>{mainVideo.description}</p></div>
          </a>
          <div className="clinic-video-list">{moreVideos.map((video, index) => <a key={video.youtubeId}
            href={`https://www.youtube.com/watch?v=${video.youtubeId}`} target="_blank" rel="noopener noreferrer">
            <div className="clinic-video-art"><img src={index === 0 ? '/images/clinic-family.webp' : '/images/clinic-consultation.webp'}
              alt="" loading="lazy" width={1400} height={933} /><span className="clinic-play"><Icon name="play" size={17} /></span></div>
            <div><small>{video.publisher} · YouTube</small><h3>{video.title}</h3></div>
          </a>)}</div>
        </div>
      </div>
    </section>
    <div className="clinic-home-cta"><div className="clinic-wrap">
      <div><h2>Đặt lịch khám trực tuyến</h2><p>Chọn dịch vụ, bác sĩ và khung giờ phù hợp với bạn.</p></div>
      <Link className="clinic-btn clinic-btn-white" to="/booking"><Icon name="calendar" size={19} />Đặt lịch khám</Link>
    </div></div>
  </main>
}
