import { ref, watch } from 'vue';
import {
  activeLine,
  activeProfile,
  latencies,
  measureAllActiveLines,
  pushToast,
  switchActiveLine,
} from '@/stores/appState';
import type { EdgeLine, LineLatency } from '@/types/media';

const STORAGE_ROUTING_KEY = 'cas_smart_routing_v1';
const ONLINE_RECHECK_DEBOUNCE_MS = 1800;
const MIN_SWITCH_GAIN_MS = 40;
const MIN_SWITCH_RATIO = 0.75;
const ABSOLUTE_SWITCH_GAIN_MS = 120;

interface PersistedSmartRouting {
  autoSelectFastest: boolean;
  lockedLineId: string;
  autoFailoverPrompt: boolean;
}

interface NetworkInformationLike {
  addEventListener?: (type: string, listener: () => void) => void;
  removeEventListener?: (type: string, listener: () => void) => void;
}

function loadSmartRoutingPrefs(): PersistedSmartRouting {
  if (typeof window === 'undefined') {
    return {
      autoSelectFastest: true,
      lockedLineId: '',
      autoFailoverPrompt: true,
    };
  }
  try {
    const raw = window.localStorage.getItem(STORAGE_ROUTING_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<PersistedSmartRouting>;
      return {
        autoSelectFastest:
          typeof parsed.autoSelectFastest === 'boolean' ? parsed.autoSelectFastest : true,
        lockedLineId: typeof parsed.lockedLineId === 'string' ? parsed.lockedLineId : '',
        autoFailoverPrompt:
          typeof parsed.autoFailoverPrompt === 'boolean' ? parsed.autoFailoverPrompt : true,
      };
    }
  } catch {
    // 忽略损坏的本地缓存
  }
  return {
    autoSelectFastest: true,
    lockedLineId: '',
    autoFailoverPrompt: true,
  };
}

const initialPrefs = loadSmartRoutingPrefs();

/** 智能自动选最快线路开关 */
export const autoSelectFastest = ref<boolean>(initialPrefs.autoSelectFastest);

/** 手动锁定的线路编号（锁定后不会自动切走） */
export const lockedLineId = ref<string>(initialPrefs.lockedLineId);

/** 播放卡顿或失败时自动推荐/一键切备用健康线路开关 */
export const autoFailoverPrompt = ref<boolean>(initialPrefs.autoFailoverPrompt);

/** 最近一次自动切线的简短说明 */
export const lastAutoSwitchNote = ref<string>('');

/** 是否正在执行全线路测速优选 */
export const isRoutingMeasuring = ref<boolean>(false);

let routingSeq = 0;
let networkCleanup: (() => void) | null = null;

function persistSmartRoutingPrefs(): void {
  if (typeof window === 'undefined') return;
  try {
    const payload: PersistedSmartRouting = {
      autoSelectFastest: autoSelectFastest.value,
      lockedLineId: lockedLineId.value,
      autoFailoverPrompt: autoFailoverPrompt.value,
    };
    window.localStorage.setItem(STORAGE_ROUTING_KEY, JSON.stringify(payload));
  } catch {
    // 忽略存储空间不足错误
  }
}

watch([autoSelectFastest, lockedLineId, autoFailoverPrompt], () => {
  persistSmartRoutingPrefs();
});

export function setAutoSelectFastest(v: boolean): void {
  autoSelectFastest.value = Boolean(v);
  persistSmartRoutingPrefs();
}

export function setAutoFailoverPrompt(v: boolean): void {
  autoFailoverPrompt.value = Boolean(v);
  persistSmartRoutingPrefs();
}

export function setLockedLine(lineId: string): void {
  lockedLineId.value = (lineId || '').trim();
  persistSmartRoutingPrefs();
}

export function toggleLockLine(lineId: string): boolean {
  const clean = (lineId || '').trim();
  if (!clean) {
    lockedLineId.value = '';
    persistSmartRoutingPrefs();
    return false;
  }
  const willLock = lockedLineId.value !== clean;
  lockedLineId.value = willLock ? clean : '';
  persistSmartRoutingPrefs();
  return willLock;
}

function hasValidLatency(stat: LineLatency | undefined): stat is LineLatency & { ms: number } {
  return Boolean(stat && stat.ok && typeof stat.ms === 'number' && Number.isFinite(stat.ms));
}

function isLineLockedInProfile(lines: EdgeLine[]): EdgeLine | null {
  if (!lockedLineId.value) return null;
  return lines.find((line) => line.id === lockedLineId.value) || null;
}

/**
 * 测速并智能选择当前影库最快的健康线路。
 * 除非传入 force=true，否则已锁定线路或关闭自动优选时不会擅自切换；
 * 仅在当前线路不可用或新线路延迟明显更低时才执行切换。
 */
export async function selectFastestHealthyLine(opts?: {
  silent?: boolean;
  force?: boolean;
}): Promise<EdgeLine | null> {
  const prof = activeProfile.value;
  if (!prof || prof.lines.length === 0) return null;

  const force = Boolean(opts?.force);
  const silent = Boolean(opts?.silent);

  if (!force) {
    if (!autoSelectFastest.value) {
      return activeLine.value;
    }
    const locked = isLineLockedInProfile(prof.lines);
    if (locked) {
      return locked;
    }
  }

  const seq = ++routingSeq;
  isRoutingMeasuring.value = true;
  try {
    await measureAllActiveLines();
  } finally {
    if (seq === routingSeq) {
      isRoutingMeasuring.value = false;
    }
  }

  if (seq !== routingSeq) return null;

  const latestProfile = activeProfile.value;
  if (!latestProfile || latestProfile.id !== prof.id || latestProfile.lines.length === 0) {
    return null;
  }

  if (!force) {
    const lockedAfter = isLineLockedInProfile(latestProfile.lines);
    if (lockedAfter) {
      return lockedAfter;
    }
  }

  const healthy: Array<{ line: EdgeLine; ms: number }> = [];
  for (const line of latestProfile.lines) {
    const stat = latencies[line.id];
    if (hasValidLatency(stat)) {
      healthy.push({ line, ms: stat.ms });
    }
  }

  if (healthy.length === 0) {
    return null;
  }

  healthy.sort((a, b) => a.ms - b.ms);
  const best = healthy[0];
  const current = activeLine.value;

  if (!current || current.id === best.line.id) {
    return best.line;
  }

  const currentStat = latencies[current.id];
  const currentHealthy = hasValidLatency(currentStat);

  let shouldSwitch = false;
  if (!currentHealthy) {
    shouldSwitch = true;
  } else {
    const gainMs = currentStat.ms - best.ms;
    if (force) {
      shouldSwitch = best.ms < currentStat.ms;
    } else {
      shouldSwitch =
        (gainMs >= MIN_SWITCH_GAIN_MS && best.ms <= currentStat.ms * MIN_SWITCH_RATIO) ||
        gainMs >= ABSOLUTE_SWITCH_GAIN_MS;
    }
  }

  if (!shouldSwitch) {
    return current;
  }

  const switched = switchActiveLine(best.line.id, true);
  if (!switched) {
    return current;
  }

  const roundedMs = Math.max(1, Math.round(best.ms));
  const note = !currentHealthy
    ? `已自动切换至健康线路「${best.line.name}」（延迟 ${roundedMs} 毫秒）`
    : `已自动切换至更快线路「${best.line.name}」（延迟 ${roundedMs} 毫秒）`;

  lastAutoSwitchNote.value = note;
  if (!silent) {
    pushToast('info', note);
  }
  return best.line;
}

/**
 * 返回除当前线路外最快的备用健康线路，供播放出错/卡顿时一键切换。
 * 优先按已测延迟从低到高选取健康线路；若存在尚未测速的备用线路则作为次选；
 * 已确认不可用的离线线路不会被推荐。
 */
export function getNextFallbackHealthyLine(currentLineId?: string): EdgeLine | null {
  const prof = activeProfile.value;
  if (!prof || prof.lines.length <= 1) return null;

  const excludeId = currentLineId || activeLine.value?.id || '';
  const alternatives = prof.lines.filter((line) => line.id !== excludeId);
  if (alternatives.length === 0) return null;

  const healthy: Array<{ line: EdgeLine; ms: number }> = [];
  const untested: EdgeLine[] = [];

  for (const line of alternatives) {
    const stat = latencies[line.id];
    if (hasValidLatency(stat)) {
      healthy.push({ line, ms: stat.ms });
    } else if (!stat) {
      untested.push(line);
    }
  }

  if (healthy.length > 0) {
    healthy.sort((a, b) => a.ms - b.ms);
    return healthy[0].line;
  }

  return untested[0] || null;
}

/**
 * 安装网络状态变化自动测速切线监听（如在家中 Wi-Fi 与外出流量之间切换时自动防抖重测）。
 * 返回卸载监听的清理函数。
 */
export function installNetworkAutoRouting(): () => void {
  if (typeof window === 'undefined') {
    return () => undefined;
  }
  if (networkCleanup) {
    return networkCleanup;
  }

  let debounceTimer: number | null = null;

  const scheduleAutoCheck = () => {
    if (debounceTimer !== null) {
      window.clearTimeout(debounceTimer);
    }
    debounceTimer = window.setTimeout(() => {
      debounceTimer = null;
      if (!autoSelectFastest.value) return;
      const prof = activeProfile.value;
      if (!prof || prof.lines.length < 2) return;
      if (isLineLockedInProfile(prof.lines)) return;
      void selectFastestHealthyLine({ silent: false });
    }, ONLINE_RECHECK_DEBOUNCE_MS);
  };

  window.addEventListener('online', scheduleAutoCheck);

  const navConnection = (
    navigator as Navigator & { connection?: NetworkInformationLike }
  ).connection;
  if (navConnection && typeof navConnection.addEventListener === 'function') {
    navConnection.addEventListener('change', scheduleAutoCheck);
  }

  networkCleanup = () => {
    if (debounceTimer !== null) {
      window.clearTimeout(debounceTimer);
      debounceTimer = null;
    }
    window.removeEventListener('online', scheduleAutoCheck);
    if (navConnection && typeof navConnection.removeEventListener === 'function') {
      navConnection.removeEventListener('change', scheduleAutoCheck);
    }
    networkCleanup = null;
  };

  return networkCleanup;
}
