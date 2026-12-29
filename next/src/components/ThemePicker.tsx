import { useEffect, useRef, useState } from "react";
import { Check, ChevronDown, Palette } from "lucide-react";
import { THEMES, ThemeDef, ThemeId } from "../types";

interface ThemePickerProps {
  themeId: ThemeId;
  onSelect: (id: ThemeId) => void;
}

export function ThemePicker({ themeId, onSelect }: ThemePickerProps) {
  const [open, setOpen] = useState(false);
  const wrapRef = useRef<HTMLDivElement>(null);
  const active = THEMES.find((t) => t.id === themeId) ?? THEMES[0];

  useEffect(() => {
    const onDocClick = (ev: MouseEvent) => {
      if (wrapRef.current && !wrapRef.current.contains(ev.target as Node)) {
        setOpen(false);
      }
    };
    const onKey = (ev: KeyboardEvent) => {
      if (ev.key === "Escape") setOpen(false);
    };
    document.addEventListener("mousedown", onDocClick);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onDocClick);
      document.removeEventListener("keydown", onKey);
    };
  }, []);

  const currentGroup = THEMES.filter((t) => t.group === "current");
  const classicGroup = THEMES.filter((t) => t.group === "classic");

  const renderRow = (t: ThemeDef) => {
    const isSel = t.id === themeId;
    return (
      <button
        key={t.id}
        onClick={() => {
          onSelect(t.id);
          setOpen(false);
        }}
        className={`w-full px-2.5 py-2 rounded-lg flex items-center justify-between gap-2 text-left cursor-pointer transition border ${
          isSel
            ? "bg-[var(--card-sel)] border-[rgba(var(--accent-rgb),0.55)] text-[var(--fg)]"
            : "bg-transparent border-transparent text-[var(--fg-muted)] hover:bg-[var(--surface)] hover:text-[var(--fg)]"
        }`}
      >
        <div className="flex items-center gap-2.5 min-w-0">
          <div className="flex items-center -space-x-1 shrink-0">
            <span
              className="w-3.5 h-3.5 rounded-full border border-black/30"
              style={{ backgroundColor: t.bg }}
            />
            <span
              className="w-3.5 h-3.5 rounded-full border border-black/30"
              style={{ backgroundColor: t.accent }}
            />
            <span
              className="w-3.5 h-3.5 rounded-full border border-black/30"
              style={{ backgroundColor: t.accent2 }}
            />
          </div>
          <div className="min-w-0">
            <div className="text-[11.5px] font-bold leading-tight truncate">
              {t.label}
            </div>
            <div className="text-[10px] text-[var(--fg-subtle)] truncate">
              {t.desc}
            </div>
          </div>
        </div>
        <div className="flex items-center gap-1.5 shrink-0">
          <span className="font-mono text-[8.5px] uppercase px-1.5 py-0.5 rounded bg-[var(--surface)] text-[var(--fg-subtle)] border border-[var(--border)]">
            {t.dark ? "Dark" : "Light"}
          </span>
          {isSel && <Check className="w-3.5 h-3.5 text-[var(--accent)]" />}
        </div>
      </button>
    );
  };

  return (
    <div ref={wrapRef} className="relative">
      <button
        onClick={() => setOpen((v) => !v)}
        title="Choose theme (all 10 current & classic ButterCream palettes)"
        className="px-2.5 h-7 rounded-lg text-[11px] font-semibold flex items-center gap-1.5 bg-[var(--surface)] text-[var(--fg-muted)] border border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.55)] hover:text-[var(--fg)] cursor-pointer transition"
      >
        <span
          className="w-2.5 h-2.5 rounded-full border border-black/30"
          style={{ backgroundColor: active.accent }}
        />
        <Palette className="w-3.5 h-3.5" />
        <span className="hidden sm:inline">{active.label}</span>
        <ChevronDown className="w-3 h-3 opacity-75" />
      </button>

      {open && (
        <div className="absolute right-0 mt-2 w-72 rounded-xl p-2 z-50 bc-glass shadow-2xl border border-[var(--border-strong)] max-h-[75vh] overflow-y-auto bc-scroll">
          <div className="px-2 py-1 text-[9.5px] font-mono font-bold uppercase tracking-wider text-[var(--fg-subtle)]">
            Current Schemes (6)
          </div>
          <div className="space-y-0.5">{currentGroup.map(renderRow)}</div>
          <div className="my-2 h-px bg-[var(--border)]" />
          <div className="px-2 py-1 text-[9.5px] font-mono font-bold uppercase tracking-wider text-[var(--fg-subtle)]">
            Classic &amp; Legacy (4)
          </div>
          <div className="space-y-0.5">{classicGroup.map(renderRow)}</div>
        </div>
      )}
    </div>
  );
}
