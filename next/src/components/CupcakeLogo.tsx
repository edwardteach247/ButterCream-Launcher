import { useId } from "react";
import { ThemeId } from "../types";

interface LogoPalette {
  badgeTop: string;
  badgeMid: string;
  badgeBot: string;
  ringStart: string;
  ringMid: string;
  ringEnd: string;
  cup0: string;
  cup1: string;
  cup2: string;
  cup3: string;
  pleat: string;
  stroke: string;
  frost1a: string;
  frost1b: string;
  frost1c: string;
  frost2a: string;
  frost2b: string;
  frost2c: string;
  frost3a: string;
  frost3b: string;
  frost3c: string;
  cherryHi: string;
  cherryMid: string;
  cherryLow: string;
  cherryDark: string;
  spr1: string;
  spr2: string;
  spr3: string;
  spec: string;
}

const LOGO_PALETTES: Record<ThemeId, LogoPalette> = {
  buttercream: {
    badgeTop: "#2E231D", badgeMid: "#1B1512", badgeBot: "#120E0C",
    ringStart: "#FFDE9E", ringMid: "#F4C97A", ringEnd: "#F06E9C",
    cup0: "#4A3427", cup1: "#785641", cup2: "#5F4332", cup3: "#3A281E",
    pleat: "#A67C5E", stroke: "#2A1C14",
    frost1a: "#FCE1A8", frost1b: "#F4C97A", frost1c: "#D9A14A",
    frost2a: "#FFF5E4", frost2b: "#FBE0A4", frost2c: "#E7B35D",
    frost3a: "#FFFBF2", frost3b: "#FFF2DA", frost3c: "#F4C97A",
    cherryHi: "#FFA6C6", cherryMid: "#F06E9C", cherryLow: "#C84B7A", cherryDark: "#8C2A52",
    spr1: "#F06E9C", spr2: "#6EE7A8", spr3: "#FFF5E4", spec: "#FFF5E4",
  },
  buttercream_bright: {
    badgeTop: "#FFFBF2", badgeMid: "#F6ECE0", badgeBot: "#E8D9C6",
    ringStart: "#C88B2E", ringMid: "#9F6510", ringEnd: "#C84B7A",
    cup0: "#6C4C36", cup1: "#966E50", cup2: "#7E593F", cup3: "#563A28",
    pleat: "#B99170", stroke: "#3A2618",
    frost1a: "#F3D396", frost1b: "#D9A14A", frost1c: "#9F6510",
    frost2a: "#FFF5E4", frost2b: "#F5D9A0", frost2c: "#C98D32",
    frost3a: "#FFFFFF", frost3b: "#FBF0DC", frost3c: "#E4B86B",
    cherryHi: "#F695B8", cherryMid: "#C84B7A", cherryLow: "#A2335D", cherryDark: "#6E1E3C",
    spr1: "#C84B7A", spr2: "#2C9E69", spr3: "#9F6510", spec: "#FFFFFF",
  },
  buttercream_dark: {
    badgeTop: "#1B1512", badgeMid: "#100C0A", badgeBot: "#080605",
    ringStart: "#F4C97A", ringMid: "#E6B863", ringEnd: "#D95C88",
    cup0: "#34241B", cup1: "#5A3F2F", cup2: "#463124", cup3: "#251913",
    pleat: "#805C44", stroke: "#18100C",
    frost1a: "#EED091", frost1b: "#D6A34B", frost1c: "#9F7028",
    frost2a: "#F5E5C8", frost2b: "#E8C37A", frost2c: "#B88435",
    frost3a: "#FFF3DC", frost3b: "#F1D9A8", frost3c: "#D8A44E",
    cherryHi: "#EE8AB0", cherryMid: "#D95C88", cherryLow: "#A93B62", cherryDark: "#6D203C",
    spr1: "#D95C88", spr2: "#5AC88E", spr3: "#E6B863", spec: "#FFF5E4",
  },
  tokyo_hc: {
    badgeTop: "#1B2138", badgeMid: "#101424", badgeBot: "#090B12",
    ringStart: "#8BEFFF", ringMid: "#4EE1FF", ringEnd: "#FF5CA8",
    cup0: "#202744", cup1: "#36426E", cup2: "#293256", cup3: "#161B30",
    pleat: "#5A6EA8", stroke: "#0B0E1A",
    frost1a: "#9AF1FF", frost1b: "#4EE1FF", frost1c: "#1599C4",
    frost2a: "#EAFBFF", frost2b: "#A9EEFF", frost2c: "#3EC6EB",
    frost3a: "#FFFFFF", frost3b: "#D9F7FF", frost3c: "#6BE6FF",
    cherryHi: "#FFA6CE", cherryMid: "#FF5CA8", cherryLow: "#CE2E7B", cherryDark: "#7D1548",
    spr1: "#FF5CA8", spr2: "#6EE7A8", spr3: "#4EE1FF", spec: "#FFFFFF",
  },
  vice_city: {
    badgeTop: "#241942", badgeMid: "#160E2B", badgeBot: "#0D091B",
    ringStart: "#7DD3FC", ringMid: "#38BDF8", ringEnd: "#C06BFF",
    cup0: "#2D1E52", cup1: "#49317D", cup2: "#392563", cup3: "#1F1438",
    pleat: "#7956B5", stroke: "#100921",
    frost1a: "#8BD9FC", frost1b: "#38BDF8", frost1c: "#1284C9",
    frost2a: "#E5F5FF", frost2b: "#A7DEFB", frost2c: "#4AA6E8",
    frost3a: "#FFFFFF", frost3b: "#DCEFFF", frost3c: "#7B6CFF",
    cherryHi: "#E5B4FF", cherryMid: "#C06BFF", cherryLow: "#9239D6", cherryDark: "#581B8A",
    spr1: "#C06BFF", spr2: "#38BDF8", spr3: "#F4C97A", spec: "#FFFFFF",
  },
  matrix: {
    badgeTop: "#0D2414", badgeMid: "#07140A", badgeBot: "#040A05",
    ringStart: "#86EFAC", ringMid: "#00E65A", ringEnd: "#10B981",
    cup0: "#0A2413", cup1: "#144A26", cup2: "#0E361C", cup3: "#06170C",
    pleat: "#22C55E", stroke: "#031006",
    frost1a: "#6EE7A8", frost1b: "#00E65A", frost1c: "#059669",
    frost2a: "#DCFFE9", frost2b: "#7CF7B4", frost2c: "#10B981",
    frost3a: "#F0FFF6", frost3b: "#BDFAD6", frost3c: "#34D399",
    cherryHi: "#A7F3D0", cherryMid: "#10B981", cherryLow: "#047857", cherryDark: "#064E3B",
    spr1: "#00E65A", spr2: "#E2FFE8", spr3: "#34D399", spec: "#FFFFFF",
  },
  velvet: {
    badgeTop: "#2E1721", badgeMid: "#1E0F16", badgeBot: "#140C0F",
    ringStart: "#FFA6C6", ringMid: "#F06E9C", ringEnd: "#F4C97A",
    cup0: "#4A2232", cup1: "#753850", cup2: "#5F2D40", cup3: "#361823",
    pleat: "#A85675", stroke: "#230F17",
    frost1a: "#FFB5CF", frost1b: "#F06E9C", frost1c: "#B83D69",
    frost2a: "#FFF0F5", frost2b: "#FBC4D8", frost2c: "#E06190",
    frost3a: "#FFF7FA", frost3b: "#FFE4EE", frost3c: "#F06E9C",
    cherryHi: "#FFE6AE", cherryMid: "#F4C97A", cherryLow: "#C99235", cherryDark: "#855913",
    spr1: "#F4C97A", spr2: "#6EE7A8", spr3: "#FFF5E4", spec: "#FFF5E4",
  },
  midnight: {
    badgeTop: "#1F263B", badgeMid: "#141928", badgeBot: "#0E111B",
    ringStart: "#FFDE9E", ringMid: "#F4C97A", ringEnd: "#F06E9C",
    cup0: "#202A44", cup1: "#34446B", cup2: "#293657", cup3: "#161D30",
    pleat: "#5A6EA0", stroke: "#0B0E18",
    frost1a: "#FCE1A8", frost1b: "#F4C97A", frost1c: "#C9933C",
    frost2a: "#FFF5E4", frost2b: "#F5D99E", frost2c: "#D9A44B",
    frost3a: "#FFFBF2", frost3b: "#F6E7C8", frost3c: "#F4C97A",
    cherryHi: "#FFA6C6", cherryMid: "#F06E9C", cherryLow: "#C84B7A", cherryDark: "#8C2A52",
    spr1: "#F06E9C", spr2: "#6EE7A8", spr3: "#F4C97A", spec: "#FFF5E4",
  },
  obsidian: {
    badgeTop: "#2B2B2B", badgeMid: "#181818", badgeBot: "#0C0C0C",
    ringStart: "#FFFFFF", ringMid: "#D4D4D4", ringEnd: "#737373",
    cup0: "#262626", cup1: "#454545", cup2: "#363636", cup3: "#1A1A1A",
    pleat: "#737373", stroke: "#0A0A0A",
    frost1a: "#E5E5E5", frost1b: "#BDBDBD", frost1c: "#7D7D7D",
    frost2a: "#FFFFFF", frost2b: "#E0E0E0", frost2c: "#A3A3A3",
    frost3a: "#FFFFFF", frost3b: "#F5F5F5", frost3c: "#C7C7C7",
    cherryHi: "#FFFFFF", cherryMid: "#B8B8B8", cherryLow: "#787878", cherryDark: "#404040",
    spr1: "#FFFFFF", spr2: "#A3A3A3", spr3: "#D4D4D4", spec: "#FFFFFF",
  },
  frosting: {
    badgeTop: "#FFFBF5", badgeMid: "#F5EBDF", badgeBot: "#E6D7C3",
    ringStart: "#D49B45", ringMid: "#9F6510", ringEnd: "#C84B7A",
    cup0: "#6C4C36", cup1: "#946C4E", cup2: "#7D593E", cup3: "#543A26",
    pleat: "#B99170", stroke: "#382418",
    frost1a: "#F3D396", frost1b: "#D9A14A", frost1c: "#9F6510",
    frost2a: "#FFF6EA", frost2b: "#F5D9A0", frost2c: "#C98D32",
    frost3a: "#FFFFFF", frost3b: "#FAF0E1", frost3c: "#E4B86B",
    cherryHi: "#F695B8", cherryMid: "#C84B7A", cherryLow: "#A2335D", cherryDark: "#6E1E3C",
    spr1: "#C84B7A", spr2: "#2C9E69", spr3: "#9F6510", spec: "#FFFFFF",
  },
};

interface CupcakeLogoProps {
  themeId: ThemeId;
  className?: string;
}

export function CupcakeLogo({ themeId, className }: CupcakeLogoProps) {
  const uid = useId().replace(/:/g, "");
  const p = LOGO_PALETTES[themeId] ?? LOGO_PALETTES.buttercream;

  return (
    <svg
      xmlns="http://www.w3.org/2000/svg"
      viewBox="0 0 256 256"
      role="img"
      aria-label="ButterCream Cupcake"
      className={className}
    >
      <defs>
        <radialGradient id={`${uid}-bg`} cx="44%" cy="34%" r="68%">
          <stop offset="0%" stopColor={p.badgeTop} />
          <stop offset="55%" stopColor={p.badgeMid} />
          <stop offset="100%" stopColor={p.badgeBot} />
        </radialGradient>
        <radialGradient id={`${uid}-glow`} cx="50%" cy="46%" r="44%">
          <stop offset="0%" stopColor={p.ringMid} stopOpacity="0.24" />
          <stop offset="60%" stopColor={p.ringEnd} stopOpacity="0.1" />
          <stop offset="100%" stopColor={p.badgeBot} stopOpacity="0" />
        </radialGradient>
        <linearGradient id={`${uid}-ring`} x1="12%" y1="8%" x2="88%" y2="92%">
          <stop offset="0%" stopColor={p.ringStart} />
          <stop offset="42%" stopColor={p.ringMid} />
          <stop offset="100%" stopColor={p.ringEnd} />
        </linearGradient>
        <linearGradient id={`${uid}-cup`} x1="0%" y1="0%" x2="100%" y2="10%">
          <stop offset="0%" stopColor={p.cup0} />
          <stop offset="30%" stopColor={p.cup1} />
          <stop offset="62%" stopColor={p.cup2} />
          <stop offset="100%" stopColor={p.cup3} />
        </linearGradient>
        <linearGradient id={`${uid}-f1`} x1="20%" y1="0%" x2="80%" y2="100%">
          <stop offset="0%" stopColor={p.frost1a} />
          <stop offset="52%" stopColor={p.frost1b} />
          <stop offset="100%" stopColor={p.frost1c} />
        </linearGradient>
        <linearGradient id={`${uid}-f2`} x1="22%" y1="0%" x2="82%" y2="100%">
          <stop offset="0%" stopColor={p.frost2a} />
          <stop offset="55%" stopColor={p.frost2b} />
          <stop offset="100%" stopColor={p.frost2c} />
        </linearGradient>
        <linearGradient id={`${uid}-f3`} x1="28%" y1="0%" x2="78%" y2="100%">
          <stop offset="0%" stopColor={p.frost3a} />
          <stop offset="60%" stopColor={p.frost3b} />
          <stop offset="100%" stopColor={p.frost3c} />
        </linearGradient>
        <radialGradient id={`${uid}-ch`} cx="35%" cy="30%" r="70%">
          <stop offset="0%" stopColor={p.cherryHi} />
          <stop offset="40%" stopColor={p.cherryMid} />
          <stop offset="82%" stopColor={p.cherryLow} />
          <stop offset="100%" stopColor={p.cherryDark} />
        </radialGradient>
        <radialGradient id={`${uid}-sh`} cx="50%" cy="50%" r="50%">
          <stop offset="0%" stopColor="#070504" stopOpacity="0.62" />
          <stop offset="100%" stopColor="#070504" stopOpacity="0" />
        </radialGradient>
      </defs>

      <circle cx="128" cy="128" r="120" fill={`url(#${uid}-bg)`} />
      <circle cx="128" cy="128" r="114" fill={`url(#${uid}-glow)`} />
      <circle cx="128" cy="128" r="120" fill="none" stroke={`url(#${uid}-ring)`} strokeWidth="5.5" />
      <circle cx="128" cy="128" r="114" fill="none" stroke={p.spec} strokeOpacity="0.1" strokeWidth="1.2" />

      <ellipse cx="128" cy="211" rx="58" ry="11" fill={`url(#${uid}-sh)`} />

      <g>
        <path
          d="M 73 142 L 183 142 L 166 202 C 164 208 158 211 150 211 L 106 211 C 98 211 92 208 90 202 Z"
          fill={`url(#${uid}-cup)`}
          stroke={p.stroke}
          strokeWidth="2.5"
          strokeLinejoin="round"
        />
        <path d="M 73 142 L 183 142 L 181 150 L 75 150 Z" fill={p.stroke} fillOpacity="0.4" />
        <line x1="90" y1="145" x2="101" y2="207" stroke={p.pleat} strokeWidth="3.2" strokeLinecap="round" strokeOpacity="0.7" />
        <line x1="108" y1="145" x2="114" y2="208" stroke={p.pleat} strokeWidth="3.5" strokeLinecap="round" strokeOpacity="0.78" />
        <line x1="128" y1="145" x2="128" y2="208" stroke={p.pleat} strokeWidth="3.5" strokeLinecap="round" strokeOpacity="0.72" />
        <line x1="148" y1="145" x2="142" y2="208" stroke={p.pleat} strokeWidth="3.2" strokeLinecap="round" strokeOpacity="0.6" />
        <line x1="166" y1="145" x2="155" y2="207" stroke={p.pleat} strokeWidth="2.8" strokeLinecap="round" strokeOpacity="0.5" />
        <line x1="99" y1="146" x2="107" y2="207" stroke={p.stroke} strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.65" />
        <line x1="118" y1="146" x2="121" y2="208" stroke={p.stroke} strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.62" />
        <line x1="138" y1="146" x2="135" y2="208" stroke={p.stroke} strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.65" />
        <line x1="157" y1="146" x2="149" y2="207" stroke={p.stroke} strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.68" />
      </g>

      <g>
        <path
          d="M 65 137 C 62 121, 77 109, 95 110 C 106 105, 150 105, 161 110 C 179 109, 194 121, 191 137 C 189 147, 177 151, 167 148 C 159 152, 146 152, 138 148 C 132 152, 124 152, 118 148 C 110 152, 97 152, 89 148 C 79 151, 67 147, 65 137 Z"
          fill={`url(#${uid}-f1)`}
          stroke={p.stroke}
          strokeWidth="2.4"
          strokeLinejoin="round"
        />
        <path d="M 78 136 C 98 142, 158 142, 178 135" fill="none" stroke={p.frost1c} strokeWidth="2.2" strokeLinecap="round" strokeOpacity="0.45" />
        <path
          d="M 79 114 C 76 99, 92 86, 112 87 L 144 87 C 164 86, 180 99, 177 114 C 175 124, 162 128, 150 125 C 140 129, 116 129, 106 125 C 94 128, 81 124, 79 114 Z"
          fill={`url(#${uid}-f2)`}
          stroke={p.stroke}
          strokeWidth="2.2"
          strokeLinejoin="round"
        />
        <path d="M 92 103 C 106 96, 132 95, 148 99" fill="none" stroke="#FFFFFF" strokeWidth="3.2" strokeLinecap="round" strokeOpacity="0.68" />
        <path
          d="M 97 92 C 94 78, 107 65, 127 65 C 148 65, 162 78, 159 92 C 157 101, 145 104, 134 102 C 126 105, 118 104, 111 102 C 103 103, 98 99, 97 92 Z"
          fill={`url(#${uid}-f3)`}
          stroke={p.stroke}
          strokeWidth="2.2"
          strokeLinejoin="round"
        />
        <path d="M 107 82 C 115 74, 128 72, 138 75" fill="none" stroke="#FFFFFF" strokeWidth="3" strokeLinecap="round" strokeOpacity="0.8" />
      </g>

      <g>
        <path d="M 131 46 C 134 34, 145 27, 156 29" fill="none" stroke={p.pleat} strokeWidth="4" strokeLinecap="round" />
        <path d="M 131 46 C 134 34, 145 27, 156 29" fill="none" stroke={p.ringMid} strokeWidth="1.3" strokeLinecap="round" strokeOpacity="0.7" />
        <ellipse cx="128" cy="72" rx="16" ry="5" fill={p.frost1c} fillOpacity="0.28" />
        <circle cx="128" cy="58" r="17" fill={`url(#${uid}-ch)`} stroke={p.stroke} strokeWidth="2.2" />
        <ellipse cx="121.5" cy="51.5" rx="5.2" ry="3.2" transform="rotate(-28 121.5 51.5)" fill={p.spec} fillOpacity="0.88" />
        <circle cx="117" cy="58" r="1.8" fill={p.spec} fillOpacity="0.6" />
      </g>

      <g stroke={p.stroke} strokeWidth="0.9">
        <rect x="82" y="122" width="11" height="4.2" rx="2.1" transform="rotate(-24 87.5 124)" fill={p.spr1} />
        <rect x="116" y="131" width="11" height="4.2" rx="2.1" transform="rotate(14 121.5 133)" fill={p.spr2} />
        <rect x="158" y="125" width="11" height="4.2" rx="2.1" transform="rotate(-18 163.5 127)" fill={p.spr3} />
        <rect x="96" y="106" width="10" height="4" rx="2" transform="rotate(26 101 108)" fill={p.spr2} />
        <rect x="142" y="108" width="10" height="4" rx="2" transform="rotate(-30 147 110)" fill={p.spr1} />
        <rect x="108" y="85" width="9" height="3.8" rx="1.9" transform="rotate(-15 112.5 87)" fill={p.ringMid} />
        <rect x="140" y="84" width="9" height="3.8" rx="1.9" transform="rotate(24 144.5 86)" fill={p.spr1} />
      </g>
    </svg>
  );
}
