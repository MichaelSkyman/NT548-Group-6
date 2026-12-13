import { useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import Icon from '../Icon'

// Banner quảng cáo (placeholder/demo) dính đáy màn hình, "kéo tới đâu banner tới đó".
// Không gắn mạng quảng cáo thật — chỉ là ô minh hoạ, có nút đóng.
const AD_TARGET = '/topics'

export default function AdBanner() {
  const [closed, setClosed] = useState(false)
  const location = useLocation()
  const navigate = useNavigate()

  // Bấm "Tìm hiểu": nếu đang ở chính trang đích -> reload + cuộn lên đầu;
  // nếu đang ở trang khác -> điều hướng sang trang đích rồi cuộn lên đầu.
  function handleLearnMore(e) {
    e.preventDefault()
    if (location.pathname === AD_TARGET) {
      window.scrollTo({ top: 0 })
      window.location.reload()
    } else {
      navigate(AD_TARGET)
      window.scrollTo({ top: 0 })
    }
  }

  if (closed) return null

  return (
    <div className="fixed inset-x-0 bottom-0 z-40 px-3 pb-3 pointer-events-none">
      <div className="pointer-events-auto max-w-content mx-auto relative rounded-xl border border-indigo-200 bg-gradient-to-r from-indigo-600 to-violet-600 text-white shadow-2xl shadow-indigo-900/30 overflow-hidden">
        {/* Nhãn "Quảng cáo" */}
        <span className="absolute left-3 top-1.5 text-[10px] font-mono uppercase tracking-wider text-white/70">
          Quảng cáo
        </span>

        <div className="flex items-center gap-4 px-4 py-3 pr-12 sm:pt-4">
          <span className="hidden sm:flex w-10 h-10 rounded-lg bg-white/15 items-center justify-center shrink-0">
            <Icon name="campaign" className="text-2xl" />
          </span>
          <div className="min-w-0 flex-1">
            <p className="font-semibold text-sm sm:text-base leading-tight truncate">
              🚀 Nâng trình DevOps — Khoá học &amp; lộ trình thực chiến
            </p>
            <p className="text-white/80 text-xs sm:text-sm truncate">
              Banner minh hoạ (demo) — vị trí dành cho quảng cáo.
            </p>
          </div>
          <a
            href={AD_TARGET}
            onClick={handleLearnMore}
            className="hidden sm:inline-flex shrink-0 h-9 px-4 rounded-lg bg-white text-indigo-700 font-semibold text-sm items-center gap-1 hover:bg-indigo-50 transition-colors"
          >
            Tìm hiểu
            <Icon name="arrow_forward" className="text-base" />
          </a>
        </div>

        <button
          type="button"
          onClick={() => setClosed(true)}
          aria-label="Đóng quảng cáo"
          className="absolute right-2 top-1/2 -translate-y-1/2 w-8 h-8 rounded-full bg-white/15 hover:bg-white/30 text-white flex items-center justify-center transition-colors"
        >
          <Icon name="close" className="text-lg" />
        </button>
      </div>
    </div>
  )
}
