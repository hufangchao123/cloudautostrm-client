import { ref } from 'vue';

const STORAGE_SEARCH_HISTORY_KEY = 'cas_search_history_v1';
const STORAGE_SKIP_PREFS_KEY = 'cas_skip_prefs_v1';
const MAX_SEARCH_HISTORY = 16;
const MAX_SKIP_PREFS_ENTRIES = 200;
const MAX_SKIP_SECONDS = 1800;

export interface SkipConfig {
  introSec: number;
  outroSec: number;
  autoSkipIntro: boolean;
}

const DEFAULT_SKIP_CONFIG: SkipConfig = {
  introSec: 0,
  outroSec: 0,
  autoSkipIntro: false,
};

function sanitizeSkipSeconds(raw: unknown): number {
  if (typeof raw !== 'number' || !Number.isFinite(raw)) return 0;
  return Math.min(MAX_SKIP_SECONDS, Math.max(0, Math.round(raw)));
}

function normalizeSkipConfig(raw?: Partial<SkipConfig> | null): SkipConfig {
  if (!raw || typeof raw !== 'object') {
    return { ...DEFAULT_SKIP_CONFIG };
  }
  return {
    introSec: sanitizeSkipSeconds(raw.introSec),
    outroSec: sanitizeSkipSeconds(raw.outroSec),
    autoSkipIntro: Boolean(raw.autoSkipIntro),
  };
}

function loadSearchHistory(): string[] {
  if (typeof window === 'undefined') return [];
  try {
    const raw = window.localStorage.getItem(STORAGE_SEARCH_HISTORY_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    const seen = new Set<string>();
    const list: string[] = [];
    for (const entry of parsed) {
      if (typeof entry !== 'string') continue;
      const clean = entry.trim();
      if (!clean) continue;
      const lower = clean.toLowerCase();
      if (seen.has(lower)) continue;
      seen.add(lower);
      list.push(clean);
      if (list.length >= MAX_SEARCH_HISTORY) break;
    }
    return list;
  } catch {
    return [];
  }
}

function persistSearchHistory(list: string[]): void {
  if (typeof window === 'undefined') return;
  try {
    window.localStorage.setItem(STORAGE_SEARCH_HISTORY_KEY, JSON.stringify(list));
  } catch {
    // 忽略本地存储写入失败
  }
}

function loadSkipPrefs(): Record<string, SkipConfig> {
  if (typeof window === 'undefined') return {};
  try {
    const raw = window.localStorage.getItem(STORAGE_SKIP_PREFS_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
    const map: Record<string, SkipConfig> = {};
    for (const [key, val] of Object.entries(parsed as Record<string, unknown>)) {
      const cleanKey = key.trim();
      if (!cleanKey || !val || typeof val !== 'object') continue;
      map[cleanKey] = normalizeSkipConfig(val as Partial<SkipConfig>);
    }
    return map;
  } catch {
    return {};
  }
}

function persistSkipPrefs(map: Record<string, SkipConfig>): void {
  if (typeof window === 'undefined') return;
  try {
    window.localStorage.setItem(STORAGE_SKIP_PREFS_KEY, JSON.stringify(map));
  } catch {
    // 忽略本地存储写入失败
  }
}

/** 最近搜索记录（最多保留 16 条） */
export const searchHistory = ref<string[]>(loadSearchHistory());

/** 按剧集或影片保存的跳过片头/片尾设置 */
export const skipPrefsMap = ref<Record<string, SkipConfig>>(loadSkipPrefs());

/**
 * 记录一条搜索关键词（去重后置顶，最多保留 16 条）。
 */
export function recordSearchKeyword(kw: string): void {
  const clean = (kw || '').trim();
  if (!clean) return;
  const lower = clean.toLowerCase();
  const next = [
    clean,
    ...searchHistory.value.filter((item) => item.toLowerCase() !== lower),
  ].slice(0, MAX_SEARCH_HISTORY);
  searchHistory.value = next;
  persistSearchHistory(next);
}

/**
 * 删除单条搜索记录。
 */
export function removeSearchKeyword(kw: string): void {
  const clean = (kw || '').trim();
  if (!clean) return;
  const lower = clean.toLowerCase();
  const next = searchHistory.value.filter((item) => item.toLowerCase() !== lower);
  searchHistory.value = next;
  persistSearchHistory(next);
}

/**
 * 清空全部搜索记录。
 */
export function clearSearchHistory(): void {
  searchHistory.value = [];
  persistSearchHistory([]);
}

/**
 * 读取指定剧集或影片的跳过片头/片尾配置。
 */
export function getSkipConfig(seriesOrItemId: string): SkipConfig {
  const key = (seriesOrItemId || '').trim();
  if (!key) return { ...DEFAULT_SKIP_CONFIG };
  const found = skipPrefsMap.value[key];
  return found ? { ...found } : { ...DEFAULT_SKIP_CONFIG };
}

/**
 * 保存指定剧集或影片的跳过片头/片尾配置。
 */
export function setSkipConfig(
  seriesOrItemId: string,
  cfg: Partial<SkipConfig>
): SkipConfig {
  const key = (seriesOrItemId || '').trim();
  if (!key) return { ...DEFAULT_SKIP_CONFIG };

  const current = getSkipConfig(key);
  const nextCfg = normalizeSkipConfig({
    introSec: cfg.introSec !== undefined ? cfg.introSec : current.introSec,
    outroSec: cfg.outroSec !== undefined ? cfg.outroSec : current.outroSec,
    autoSkipIntro:
      cfg.autoSkipIntro !== undefined ? cfg.autoSkipIntro : current.autoSkipIntro,
  });

  const nextMap = { ...skipPrefsMap.value };
  if (nextCfg.introSec === 0 && nextCfg.outroSec === 0 && !nextCfg.autoSkipIntro) {
    delete nextMap[key];
  } else {
    // 移至末尾以便超出上限时淘汰最久未更新的条目
    delete nextMap[key];
    nextMap[key] = nextCfg;
    const keys = Object.keys(nextMap);
    if (keys.length > MAX_SKIP_PREFS_ENTRIES) {
      const overflow = keys.length - MAX_SKIP_PREFS_ENTRIES;
      for (let i = 0; i < overflow; i += 1) {
        delete nextMap[keys[i]];
      }
    }
  }

  skipPrefsMap.value = nextMap;
  persistSkipPrefs(nextMap);
  return { ...nextCfg };
}
