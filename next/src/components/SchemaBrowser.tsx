import { useEffect, useMemo, useState } from "react";
import { Database, Flame, Search, SlidersHorizontal } from "lucide-react";
import { fetchSettingsSchema } from "../bridge";
import { SettingsSchemaPayload } from "../types";

export function SchemaBrowser() {
  const [payload, setPayload] = useState<SettingsSchemaPayload | null>(null);
  const [query, setQuery] = useState("");
  const [pageFilter, setPageFilter] = useState("All");
  const [whenFilter, setWhenFilter] = useState("all");

  useEffect(() => {
    fetchSettingsSchema().then(setPayload);
  }, []);

  const pages = useMemo(() => {
    if (!payload) return ["All"];
    const uniq = Array.from(new Set(payload.settings.map((s) => s.f10_page || "Other"))).sort();
    return ["All", ...uniq];
  }, [payload]);

  const filtered = useMemo(() => {
    if (!payload) return [];
    const q = query.trim().toLowerCase();
    return payload.settings.filter((s) => {
      if (pageFilter !== "All" && (s.f10_page || "Other") !== pageFilter) return false;
      if (whenFilter !== "all" && s.when !== whenFilter) return false;
      if (!q) return true;
      return (
        s.key.toLowerCase().includes(q) ||
        s.env.toLowerCase().includes(q) ||
        s.f10_page.toLowerCase().includes(q) ||
        s.domain.toLowerCase().includes(q)
      );
    });
  }, [payload, query, pageFilter, whenFilter]);

  if (!payload) {
    return (
      <div className="bc-glass rounded-2xl p-6 space-y-3 bc-view-enter">
        <div className="flex items-center gap-2 text-[var(--accent)] font-bold text-sm">
          <SlidersHorizontal className="w-4 h-4" />
          SETTINGS_SCHEMA Inspector
        </div>
        <p className="text-sm text-[var(--fg-muted)]">
          Run the native <span className="font-mono text-[var(--fg)]">ButterCream-Launcher-Next.exe</span>{" "}
          to inspect all 235 live/bundled engine settings directly from Rust.
        </p>
      </div>
    );
  }

  return (
    <div className="space-y-4 bc-view-enter">
      <div className="bc-glass rounded-2xl p-5 space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <div className="flex items-center gap-2">
              <h2 className="text-xl font-extrabold tracking-tight">
                SETTINGS_SCHEMA Parity Browser
              </h2>
              <span className="font-mono text-[10px] font-bold px-2 py-0.5 rounded-full bg-[var(--accent)] text-[var(--accent-fg)]">
                {payload.count} keys
              </span>
              <span className="inline-flex items-center gap-1 font-mono text-[10px] px-2 py-0.5 rounded-full bg-[var(--surface)] border border-[var(--border)] text-[var(--ok)]">
                <Database className="w-3 h-3" />
                {payload.source}
              </span>
            </div>
            <p className="text-xs text-[var(--fg-muted)] mt-1">
              Phase 1 read-only inspector backed by <span className="font-mono">larp.exe --dump-settings-schema</span>{" "}
              (editable Preset Workbench V2 + BC1:/BC2: codes land in Phase 3).
            </p>
          </div>
          <span className="font-mono text-[11px] text-[var(--fg-subtle)]">
            Showing {filtered.length} / {payload.count}
          </span>
        </div>

        {/* Search + Filter Controls */}
        <div className="flex flex-wrap gap-2.5 items-center">
          <div className="relative flex-1 min-w-[220px]">
            <Search className="w-3.5 h-3.5 absolute left-3 top-1/2 -translate-y-1/2 text-[var(--fg-subtle)]" />
            <input
              type="text"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="Search key, LARP_ env var, F10 page, or domain..."
              className="w-full h-9 pl-9 pr-3 rounded-xl bg-[var(--surface)] border border-[var(--border)] text-xs text-[var(--fg)] placeholder:text-[var(--fg-subtle)] focus:outline-none focus:border-[var(--accent)]"
            />
          </div>

          <select
            value={whenFilter}
            onChange={(e) => setWhenFilter(e.target.value)}
            className="h-9 px-3 rounded-xl bg-[var(--surface)] border border-[var(--border)] text-xs text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
          >
            <option value="all">All apply modes</option>
            <option value="live">Live (instant)</option>
            <option value="frame_reset">Frame Reset</option>
            <option value="restart">Restart Required</option>
          </select>
        </div>

        {/* Page Filter Chips */}
        <div className="flex flex-wrap gap-1.5">
          {pages.map((pg) => (
            <button
              key={pg}
              onClick={() => setPageFilter(pg)}
              className={`px-2.5 py-1 rounded-full text-[11px] font-semibold border cursor-pointer transition ${
                pageFilter === pg
                  ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                  : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.5)]"
              }`}
            >
              {pg}
            </button>
          ))}
        </div>
      </div>

      {/* Schema Rows */}
      <div className="grid grid-cols-1 xl:grid-cols-2 gap-2.5">
        {filtered.slice(0, 120).map((s) => {
          const whenTone =
            s.when === "live"
              ? "text-[var(--ok)] border-[var(--ok)]/30 bg-[var(--ok)]/10"
              : s.when === "frame_reset"
              ? "text-[var(--accent)] border-[rgba(var(--accent-rgb),0.35)] bg-[rgba(var(--accent-rgb),0.12)]"
              : "text-[var(--warn)] border-[var(--warn)]/30 bg-[var(--warn)]/10";
          return (
            <div
              key={s.key}
              className="bc-glass rounded-xl p-3.5 flex flex-col gap-1.5"
            >
              <div className="flex items-start justify-between gap-2">
                <div className="min-w-0">
                  <div className="font-mono font-bold text-xs text-[var(--fg)] truncate">
                    {s.key}
                  </div>
                  <div className="font-mono text-[10px] text-[var(--fg-subtle)] truncate">
                    {s.env}
                  </div>
                </div>
                <div className="flex items-center gap-1.5 shrink-0">
                  {s.affects_shader_cache && (
                    <span
                      title="Affects shader cache"
                      className="inline-flex items-center gap-0.5 font-mono text-[9px] font-bold px-1.5 py-0.5 rounded bg-[var(--danger)]/15 text-[var(--danger)] border border-[var(--danger)]/30"
                    >
                      <Flame className="w-2.5 h-2.5" />
                      Cache
                    </span>
                  )}
                  <span
                    className={`font-mono text-[9px] font-bold px-1.5 py-0.5 rounded border ${whenTone}`}
                  >
                    {s.when}
                  </span>
                </div>
              </div>
              <div className="flex items-center justify-between gap-2 text-[10.5px] font-mono pt-1 border-t border-[var(--glass-edge)]">
                <span className="text-[var(--fg-muted)] truncate">
                  {s.f10_page} · default=<span className="text-[var(--fg)]">{s.default}</span>
                </span>
                <span className="text-[var(--fg-subtle)] truncate max-w-[46%]" title={s.domain}>
                  {s.domain}
                </span>
              </div>
            </div>
          );
        })}
      </div>
      {filtered.length > 120 && (
        <p className="text-xs text-[var(--fg-subtle)] text-center">
          Showing first 120 matches — narrow with search or F10 page chips.
        </p>
      )}
    </div>
  );
}
