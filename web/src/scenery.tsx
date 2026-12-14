export function Scenery() {
  return (
    <div className="scenery" aria-hidden="true">
      <svg viewBox="0 0 1600 900" preserveAspectRatio="xMidYMax slice">
        <defs>
          <linearGradient id="day-sky" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#6eafE6" />
            <stop offset="42%" stopColor="#c5dff6" />
            <stop offset="70%" stopColor="#f6d3ae" />
            <stop offset="100%" stopColor="#f8ead8" />
          </linearGradient>
          <linearGradient id="night-sky" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#070d18" />
            <stop offset="48%" stopColor="#1a3358" />
            <stop offset="78%" stopColor="#3d2c44" />
            <stop offset="100%" stopColor="#1b2433" />
          </linearGradient>
        </defs>

        <g className="day">
          <rect width="1600" height="900" fill="url(#day-sky)" />
          <circle cx="1240" cy="168" r="86" fill="#fff4d2" opacity="0.45" />
          <circle cx="1240" cy="168" r="46" fill="#fff8e4" />
          <ellipse className="cloud" cx="280" cy="150" rx="90" ry="22" fill="#fff" opacity="0.72" />
          <ellipse className="cloud delay" cx="340" cy="168" rx="60" ry="16" fill="#fff" opacity="0.55" />
          <ellipse className="cloud" cx="760" cy="120" rx="110" ry="20" fill="#fff" opacity="0.5" />
          <path
            d="M0 560C180 470 320 520 480 450C680 360 820 500 1040 430C1240 370 1400 470 1600 410V900H0Z"
            fill="#d7e6f4"
          />
          <path
            d="M0 640C220 540 360 610 560 540C790 450 940 600 1180 530C1360 480 1480 560 1600 520V900H0Z"
            fill="#8eabc6"
          />
          <path
            d="M0 760C260 640 420 720 640 650C900 560 1080 720 1320 660C1460 620 1540 680 1600 650V900H0Z"
            fill="#5d7c9b"
          />
          <path
            d="M520 650C600 560 690 560 760 650"
            fill="#f4f7fb"
            opacity="0.85"
          />
          <path
            d="M1080 610C1140 540 1220 545 1280 620"
            fill="#f7f4ee"
            opacity="0.8"
          />
        </g>

        <g className="night">
          <rect width="1600" height="900" fill="url(#night-sky)" />
          <circle cx="1180" cy="150" r="70" fill="#f4f0e2" opacity="0.16" />
          <circle cx="1180" cy="150" r="36" fill="#f6f3e8" />
          <circle cx="180" cy="90" r="2" fill="#fff" />
          <circle cx="260" cy="150" r="1.4" fill="#fff" />
          <circle cx="420" cy="70" r="1.6" fill="#fff" />
          <circle cx="640" cy="120" r="1.3" fill="#fff" />
          <circle cx="860" cy="80" r="1.8" fill="#fff" />
          <circle cx="980" cy="160" r="1.2" fill="#fff" />
          <path
            d="M0 560C180 470 320 520 480 450C680 360 820 500 1040 430C1240 370 1400 470 1600 410V900H0Z"
            fill="#4a6a90"
          />
          <path
            d="M0 640C220 540 360 610 560 540C790 450 940 600 1180 530C1360 480 1480 560 1600 520V900H0Z"
            fill="#2c4564"
          />
          <path
            d="M0 760C260 640 420 720 640 650C900 560 1080 720 1320 660C1460 620 1540 680 1600 650V900H0Z"
            fill="#17283c"
          />
          <path d="M520 650C600 575 690 575 760 650" fill="#d9e2ee" opacity="0.35" />
          <path d="M1080 610C1140 550 1220 552 1280 620" fill="#e4e9f0" opacity="0.28" />
        </g>
      </svg>
    </div>
  );
}
