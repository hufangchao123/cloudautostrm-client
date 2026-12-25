import { nextTick, ref, watch, type WatchStopHandle } from 'vue';
import {
  activePlayback,
  closeItemDetail,
  currentTab,
  detailItemId,
  navigateTab,
  pushToast,
  showLineModal,
} from '@/stores/appState';

export type TvDirection = 'up' | 'down' | 'left' | 'right';

export type TvMediaAction =
  | 'playPause'
  | 'play'
  | 'pause'
  | 'stop'
  | 'fastForward'
  | 'rewind'
  | 'trackNext'
  | 'trackPrevious';

export interface TvRemoteNavOptions {
  /**
   * Optional custom Back handler. Return true if handled to stop default back stack navigation.
   */
  onBack?: () => boolean;
  /**
   * Optional custom media key handler. Return true if handled to stop default <video> control.
   */
  onMediaAction?: (action: TvMediaAction) => boolean;
  /**
   * Seek step in seconds for MediaFastForward / MediaRewind. Defaults to 15s.
   */
  mediaSeekSeconds?: number;
  /**
   * Seek step in seconds when pressing ArrowLeft / ArrowRight directly on an active video stage. Defaults to 10s.
   */
  arrowSeekSeconds?: number;
}

interface CasTvHostBridge {
  isTvDevice?: () => boolean;
  showKeyboard?: () => void;
  exitApp?: () => void;
}

declare global {
  interface Window {
    __CAS_ANDROID_TV__?: boolean;
    __casOnNativeTvKey?: (key: string) => boolean;
    CasTvHost?: CasTvHostBridge;
  }
}

const STORAGE_TV_MODE_KEY = 'cas_tv_mode';
const TV_CLASS_NAME = 'tv-mode';
const FOCUSED_CLASS_NAME = 'tv-focused';
const DOUBLE_BACK_EXIT_WINDOW_MS = 2200;

const TV_UA_PATTERN =
  /Android\s?TV|AOSP\s?TV|BRAVIA|MIBOX|MiTV|MITV|SHIELD|GoogleTV|SmartTV|FireTV|AFT[BMMNST]|Dangbei|CloudAutoStrmTV|Leanback|Television|Web0S|Tizen/i;

const ANDROID_GENERIC_TV_PATTERN = /Android/i;
const WORD_TV_PATTERN = /\bTV\b/i;

const FOCUSABLE_SELECTOR = [
  '[data-tv-focusable]:not([data-tv-focusable="false"])',
  'button',
  'a[href]',
  'input:not([type="hidden"])',
  'select',
  'textarea',
  '[role="button"]',
  '[role="tab"]',
  '[role="menuitem"]',
  '[tabindex]:not([tabindex="-1"])',
  '.cursor-pointer',
].join(', ');

function readQueryTvOverride(): boolean | null {
  if (typeof window === 'undefined') return null;
  try {
    const params = new URLSearchParams(window.location.search);
    const val = params.get('tv');
    if (val === null) return null;
    const lower = val.trim().toLowerCase();
    if (lower === '1' || lower === 'true' || lower === 'yes' || lower === 'on') return true;
    if (lower === '0' || lower === 'false' || lower === 'no' || lower === 'off') return false;
  } catch {
    // Ignore malformed query string
  }
  return null;
}

function readStoredTvMode(): boolean | null {
  if (typeof window === 'undefined') return null;
  try {
    const raw = window.localStorage.getItem(STORAGE_TV_MODE_KEY);
    if (raw === null) return null;
    const lower = raw.trim().toLowerCase();
    if (lower === '1' || lower === 'true') return true;
    if (lower === '0' || lower === 'false') return false;
  } catch {
    // Ignore storage access errors
  }
  return null;
}

export function detectTvEnvironment(): boolean {
  if (typeof window === 'undefined') return false;

  // 1. Explicit URL query (?tv=1 / ?tv=0) takes top precedence for testing/debugging
  const queryOverride = readQueryTvOverride();
  if (queryOverride !== null) return queryOverride;

  // 2. Manual user preference persisted in localStorage
  const stored = readStoredTvMode();
  if (stored !== null) return stored;

  // 3. Native Android TV host flag injected by MainActivity.tv.java
  if (window.__CAS_ANDROID_TV__ === true) return true;
  try {
    if (window.CasTvHost?.isTvDevice?.() === true) return true;
  } catch {
    // Ignore bridge call errors
  }

  // 4. User-Agent hardware heuristics (Xiaomi MiBox, Sony Bravia, Shield, AOSP TV, etc.)
  const ua = typeof navigator !== 'undefined' ? navigator.userAgent || '' : '';
  if (TV_UA_PATTERN.test(ua)) return true;
  if (ANDROID_GENERIC_TV_PATTERN.test(ua) && WORD_TV_PATTERN.test(ua)) return true;

  // 5. Media query heuristics: no pointer (pure D-Pad remote) or non-touch non-hover large viewport
  if (typeof window.matchMedia === 'function') {
    const noPointer = window.matchMedia('(pointer: none)').matches;
    const anyNoPointer = window.matchMedia('(any-pointer: none)').matches;
    if (noPointer && anyNoPointer) return true;

    const noHover = window.matchMedia('(hover: none)').matches;
    const coarsePointer = window.matchMedia('(pointer: coarse)').matches;
    const finePointer = window.matchMedia('(pointer: fine)').matches;
    if (noHover && !coarsePointer && !finePointer && window.innerWidth >= 960) {
      return true;
    }
  }

  return false;
}

export const isTvMode = ref<boolean>(detectTvEnvironment());

function applyTvModeDocumentClass(enabled: boolean): void {
  if (typeof document === 'undefined') return;
  const html = document.documentElement;
  if (enabled) {
    html.classList.add(TV_CLASS_NAME);
    html.setAttribute('data-tv-mode', '1');
  } else {
    html.classList.remove(TV_CLASS_NAME);
    html.removeAttribute('data-tv-mode');
    clearFocusedMarker();
  }
}

export function toggleTvMode(force?: boolean): boolean {
  const next = typeof force === 'boolean' ? force : !isTvMode.value;
  isTvMode.value = next;
  try {
    window.localStorage.setItem(STORAGE_TV_MODE_KEY, next ? '1' : '0');
  } catch {
    // Ignore storage quota errors
  }
  applyTvModeDocumentClass(next);
  if (next) {
    void nextTick(() => {
      ensureFocusInActiveScope();
    });
  }
  return next;
}

let activeFocusedEl: HTMLElement | null = null;
let lastMainStageFocusedEl: HTMLElement | null = null;
let lastBackExitPromptAt = 0;
let activeUninstall: (() => void) | null = null;

function clearFocusedMarker(): void {
  if (activeFocusedEl) {
    activeFocusedEl.classList.remove(FOCUSED_CLASS_NAME);
    activeFocusedEl = null;
  }
  if (typeof document !== 'undefined') {
    document.querySelectorAll(`.${FOCUSED_CLASS_NAME}`).forEach((node) => {
      node.classList.remove(FOCUSED_CLASS_NAME);
    });
  }
}

function isTextInputElement(el: Element | null): el is HTMLInputElement | HTMLTextAreaElement {
  if (!el) return false;
  if (el instanceof HTMLTextAreaElement) return !el.readOnly && !el.disabled;
  if (el instanceof HTMLInputElement) {
    if (el.readOnly || el.disabled) return false;
    const nonTextTypes = new Set([
      'button',
      'checkbox',
      'color',
      'file',
      'hidden',
      'image',
      'radio',
      'range',
      'reset',
      'submit',
    ]);
    return !nonTextTypes.has((el.type || 'text').toLowerCase());
  }
  return false;
}

function isElementVisible(el: HTMLElement): boolean {
  if (!el.isConnected) return false;
  if (el.hasAttribute('disabled') || el.getAttribute('aria-disabled') === 'true') return false;
  if (el.getAttribute('aria-hidden') === 'true' || el.hasAttribute('data-tv-ignore')) return false;

  const rect = el.getBoundingClientRect();
  if (rect.width < 4 || rect.height < 4) return false;

  // Walk up a bounded depth to skip display:none, visibility:hidden, opacity:0 hover overlays, or hidden inert ancestors
  let cursor: HTMLElement | null = el;
  let hops = 0;
  while (cursor && cursor !== document.body && hops < 12) {
    if (cursor.getAttribute('aria-hidden') === 'true' || cursor.hasAttribute('data-tv-ignore')) {
      return false;
    }
    const style = window.getComputedStyle(cursor);
    if (
      style.display === 'none' ||
      style.visibility === 'hidden' ||
      style.pointerEvents === 'none'
    ) {
      return false;
    }
    const opacity = Number.parseFloat(style.opacity);
    if (Number.isFinite(opacity) && opacity <= 0.02 && cursor !== document.activeElement) {
      return false;
    }
    cursor = cursor.parentElement;
    hops += 1;
  }

  return true;
}

function getNumericZIndex(el: HTMLElement): number {
  const z = Number.parseInt(window.getComputedStyle(el).zIndex, 10);
  return Number.isFinite(z) ? z : 0;
}

function isInteractiveDescendantPresent(container: HTMLElement): boolean {
  const nodes = container.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR);
  for (let i = 0; i < nodes.length; i += 1) {
    if (isElementVisible(nodes[i])) return true;
  }
  return container.querySelector('video') !== null;
}

/**
 * Resolves the topmost active focus-trapping scope (modal dialog, CinemaPlayerModal, LineSwitcherModal)
 * or falls back to document.body when no modal is open.
 */
function getActiveFocusScope(): HTMLElement {
  if (typeof document === 'undefined') {
    throw new Error('Document is unavailable');
  }

  const candidates: Array<{ el: HTMLElement; z: number }> = [];

  const explicitTraps = document.querySelectorAll<HTMLElement>(
    '[data-tv-trap], [aria-modal="true"], [role="dialog"]'
  );
  explicitTraps.forEach((el) => {
    if (isElementVisible(el) && isInteractiveDescendantPresent(el)) {
      candidates.push({ el, z: getNumericZIndex(el) + 1000 });
    }
  });

  // Also detect Teleport-to-body fullscreen overlays (e.g. CinemaPlayerModal z-[90], LineSwitcherModal z-[80])
  const bodyChildren = Array.from(document.body.children);
  for (const child of bodyChildren) {
    if (!(child instanceof HTMLElement) || child.id === 'app') continue;
    const style = window.getComputedStyle(child);
    if (style.position !== 'fixed' || style.display === 'none' || style.pointerEvents === 'none') {
      continue;
    }
    const rect = child.getBoundingClientRect();
    const coversViewport =
      rect.width >= window.innerWidth * 0.7 && rect.height >= window.innerHeight * 0.7;
    if (!coversViewport) continue;
    if (!isInteractiveDescendantPresent(child)) continue;
    if (!candidates.some((c) => c.el === child)) {
      candidates.push({ el: child, z: getNumericZIndex(child) });
    }
  }

  if (candidates.length > 0) {
    candidates.sort((a, b) => b.z - a.z);
    return candidates[0].el;
  }

  return document.getElementById('app') || document.body;
}

function collectFocusableElements(scope: HTMLElement): HTMLElement[] {
  const raw = Array.from(scope.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR));
  const visible = raw.filter((el) => isElementVisible(el));

  // Filter out redundant wrappers/children:
  // 1) If a `.cursor-pointer` div wraps visible interactive buttons (e.g., an EpisodeCard container),
  //    keep only direct clickable regions whose rect doesn't duplicate a semantic child button.
  // 2) If a PosterCard `.cursor-pointer` div wraps a hidden hover play button (already filtered by opacity<=0.02),
  //    the card div itself remains cleanly focusable!
  const visibleSet = new Set<HTMLElement>(visible);
  const deduped: HTMLElement[] = [];

  for (const el of visible) {
    const isExplicit = el.hasAttribute('data-tv-focusable');
    const isNativeControl =
      el.tagName === 'BUTTON' ||
      el.tagName === 'A' ||
      el.tagName === 'INPUT' ||
      el.tagName === 'SELECT' ||
      el.tagName === 'TEXTAREA' ||
      el.getAttribute('role') === 'button' ||
      el.getAttribute('role') === 'tab' ||
      el.getAttribute('role') === 'menuitem';

    // If a non-explicit `.cursor-pointer` ancestor wraps another visible focusable element with a nearly identical rect, skip the outer div
    if (!isExplicit && !isNativeControl) {
      const parentFocusable = el.parentElement?.closest<HTMLElement>(FOCUSABLE_SELECTOR);
      if (parentFocusable && visibleSet.has(parentFocusable)) {
        const pRect = parentFocusable.getBoundingClientRect();
        const eRect = el.getBoundingClientRect();
        if (
          Math.abs(pRect.left - eRect.left) < 12 &&
          Math.abs(pRect.top - eRect.top) < 12 &&
          Math.abs(pRect.width - eRect.width) < 16 &&
          Math.abs(pRect.height - eRect.height) < 16
        ) {
          continue;
        }
      }
    }

    // If an explicit `[data-tv-focusable]` ancestor contains nested buttons that shouldn't double-focus
    const explicitAncestor = el.parentElement?.closest<HTMLElement>('[data-tv-focusable]');
    if (explicitAncestor && explicitAncestor !== el && visibleSet.has(explicitAncestor)) {
      const aRect = explicitAncestor.getBoundingClientRect();
      const eRect = el.getBoundingClientRect();
      if (
        Math.abs(aRect.width - eRect.width) < 20 &&
        Math.abs(aRect.height - eRect.height) < 20
      ) {
        continue;
      }
    }

    deduped.push(el);
  }

  return deduped;
}

function getSidebarElement(scope: HTMLElement): HTMLElement | null {
  return scope.querySelector<HTMLElement>('[data-tv-sidebar], aside');
}

function getMainStageElement(scope: HTMLElement): HTMLElement | null {
  return scope.querySelector<HTMLElement>('[data-tv-main], main');
}

function getHorizontalRowContainer(el: HTMLElement): HTMLElement | null {
  let cursor: HTMLElement | null = el.parentElement;
  let hops = 0;
  while (cursor && cursor !== document.body && hops < 6) {
    if (cursor.hasAttribute('data-tv-row')) return cursor;
    const style = window.getComputedStyle(cursor);
    if (
      (style.overflowX === 'auto' || style.overflowX === 'scroll') &&
      cursor.scrollWidth > cursor.clientWidth + 16
    ) {
      return cursor;
    }
    cursor = cursor.parentElement;
    hops += 1;
  }
  return null;
}

function applyFocus(target: HTMLElement, scroll = true): HTMLElement {
  if (activeFocusedEl && activeFocusedEl !== target) {
    activeFocusedEl.classList.remove(FOCUSED_CLASS_NAME);
  }

  // Ensure non-native elements (e.g. PosterCard div) can hold DOM focus cleanly
  if (target.tabIndex < 0 && !target.hasAttribute('tabindex')) {
    target.setAttribute('tabindex', '-1');
  }

  try {
    target.focus({ preventScroll: true });
  } catch {
    target.focus();
  }

  if (isTvMode.value) {
    target.classList.add(FOCUSED_CLASS_NAME);
  }
  activeFocusedEl = target;

  const mainStage = document.querySelector<HTMLElement>('[data-tv-main], main');
  if (mainStage && mainStage.contains(target)) {
    lastMainStageFocusedEl = target;
  }

  if (scroll) {
    try {
      target.scrollIntoView({
        behavior: 'smooth',
        block: 'nearest',
        inline: 'center',
      });
    } catch {
      target.scrollIntoView();
    }
  }

  return target;
}

export function focusFirstInContainer(el: HTMLElement | null): HTMLElement | null {
  if (!el) return null;
  const preferred = el.querySelector<HTMLElement>('[data-tv-autofocus]');
  if (preferred && isElementVisible(preferred)) {
    return applyFocus(preferred);
  }

  const candidates = collectFocusableElements(el);
  if (candidates.length === 0) return null;

  // Prefer the first element inside main stage if focusing the whole app shell
  const mainStage = getMainStageElement(el);
  if (mainStage && mainStage !== el) {
    const mainCandidates = candidates.filter((c) => mainStage.contains(c));
    if (mainCandidates.length > 0) {
      return applyFocus(mainCandidates[0]);
    }
  }

  return applyFocus(candidates[0]);
}

function ensureFocusInActiveScope(): HTMLElement | null {
  const scope = getActiveFocusScope();
  const current = (document.activeElement as HTMLElement | null) || activeFocusedEl;
  if (current && current !== document.body && scope.contains(current) && isElementVisible(current)) {
    if (isTvMode.value) {
      current.classList.add(FOCUSED_CLASS_NAME);
    }
    activeFocusedEl = current;
    return current;
  }
  return focusFirstInContainer(scope);
}

function computeCandidateScore(
  curRect: DOMRect,
  candRect: DOMRect,
  direction: TvDirection,
  sameRow: boolean
): number | null {
  const curCx = curRect.left + curRect.width / 2;
  const curCy = curRect.top + curRect.height / 2;
  const candCx = candRect.left + candRect.width / 2;
  const candCy = candRect.top + candRect.height / 2;

  const overlapX = Math.max(0, Math.min(curRect.right, candRect.right) - Math.max(curRect.left, candRect.left));
  const overlapY = Math.max(0, Math.min(curRect.bottom, candRect.bottom) - Math.max(curRect.top, candRect.top));

  let primaryDelta = 0;
  let edgeGap = 0;
  let orthoDist = 0;

  if (direction === 'right') {
    primaryDelta = candCx - curCx;
    if (primaryDelta <= 4 || candRect.left < curRect.left + 2) return null;
    edgeGap = Math.max(0, candRect.left - curRect.right);
    orthoDist = overlapY > 0 ? Math.abs(candCy - curCy) * 0.25 : Math.abs(candCy - curCy);
  } else if (direction === 'left') {
    primaryDelta = curCx - candCx;
    if (primaryDelta <= 4 || candRect.right > curRect.right - 2) return null;
    edgeGap = Math.max(0, curRect.left - candRect.right);
    orthoDist = overlapY > 0 ? Math.abs(candCy - curCy) * 0.25 : Math.abs(candCy - curCy);
  } else if (direction === 'down') {
    primaryDelta = candCy - curCy;
    if (primaryDelta <= 4 || candRect.top < curRect.top + 2) return null;
    edgeGap = Math.max(0, candRect.top - curRect.bottom);
    orthoDist = overlapX > 0 ? Math.abs(candCx - curCx) * 0.2 : Math.abs(candCx - curCx);
  } else {
    primaryDelta = curCy - candCy;
    if (primaryDelta <= 4 || candRect.bottom > curRect.bottom - 2) return null;
    edgeGap = Math.max(0, curRect.top - candRect.bottom);
    orthoDist = overlapX > 0 ? Math.abs(candCx - curCx) * 0.2 : Math.abs(candCx - curCx);
  }

  const isHorizontal = direction === 'left' || direction === 'right';
  const hasPerpOverlap = isHorizontal ? overlapY > 4 : overlapX > 4;

  // Strongly keep left/right inside the same visual band & horizontal poster row
  let score = edgeGap + primaryDelta * 0.35 + orthoDist * (hasPerpOverlap ? 1.2 : 3.4);

  if (isHorizontal && sameRow) {
    score *= 0.45;
  }

  // For vertical moves, discourage jumping to horizontal carousel cards currently scrolled outside the viewport
  if (!isHorizontal) {
    const offscreenHorizontally = candRect.right < 0 || candRect.left > window.innerWidth;
    if (offscreenHorizontally) {
      score += 4000;
    }
  }

  return score;
}

function findNearestCandidate(
  current: HTMLElement,
  candidates: HTMLElement[],
  direction: TvDirection
): HTMLElement | null {
  const curRect = current.getBoundingClientRect();
  const curRow = getHorizontalRowContainer(current);

  let bestEl: HTMLElement | null = null;
  let bestScore = Number.POSITIVE_INFINITY;

  for (const cand of candidates) {
    if (cand === current) continue;
    const candRect = cand.getBoundingClientRect();
    const sameRow = curRow !== null && curRow.contains(cand);
    const score = computeCandidateScore(curRect, candRect, direction, sameRow);
    if (score !== null && score < bestScore) {
      bestScore = score;
      bestEl = cand;
    }
  }

  return bestEl;
}

function moveSpatialFocus(direction: TvDirection): boolean {
  const scope = getActiveFocusScope();
  const candidates = collectFocusableElements(scope);
  if (candidates.length === 0) return false;

  const activeEl =
    document.activeElement instanceof HTMLElement &&
    document.activeElement !== document.body &&
    scope.contains(document.activeElement)
      ? document.activeElement
      : activeFocusedEl && scope.contains(activeFocusedEl) && isElementVisible(activeFocusedEl)
        ? activeFocusedEl
        : null;

  if (!activeEl) {
    focusFirstInContainer(scope);
    return true;
  }

  const sidebar = getSidebarElement(scope);
  const mainStage = getMainStageElement(scope);
  const inSidebar = Boolean(sidebar && sidebar.contains(activeEl));
  const inMainStage = Boolean(mainStage && mainStage.contains(activeEl));

  // Sidebar -> Main Stage (ArrowRight)
  if (inSidebar && direction === 'right' && mainStage) {
    if (
      lastMainStageFocusedEl &&
      mainStage.contains(lastMainStageFocusedEl) &&
      isElementVisible(lastMainStageFocusedEl)
    ) {
      applyFocus(lastMainStageFocusedEl);
      return true;
    }
    const mainCandidates = candidates.filter((c) => mainStage.contains(c));
    const target = findNearestCandidate(activeEl, mainCandidates, 'right') || mainCandidates[0];
    if (target) {
      applyFocus(target);
      return true;
    }
  }

  // Keep Up/Down inside Sidebar while navigating the left rail
  if (inSidebar && (direction === 'up' || direction === 'down') && sidebar) {
    const sidebarCandidates = candidates.filter((c) => sidebar.contains(c));
    const target = findNearestCandidate(activeEl, sidebarCandidates, direction);
    if (target) {
      applyFocus(target);
      return true;
    }
    return false;
  }

  // Main Stage: try navigating inside Main Stage first, then fall back to Sidebar on ArrowLeft
  if (inMainStage && mainStage) {
    const mainCandidates = candidates.filter((c) => mainStage.contains(c));
    const insideTarget = findNearestCandidate(activeEl, mainCandidates, direction);
    if (insideTarget) {
      applyFocus(insideTarget);
      return true;
    }

    if (direction === 'left' && sidebar && isElementVisible(sidebar)) {
      lastMainStageFocusedEl = activeEl;
      const sidebarCandidates = candidates.filter((c) => sidebar.contains(c));
      if (sidebarCandidates.length > 0) {
        // Prefer the active nav item (highlighted with gold bar) or nearest vertically
        const activeNavBtn =
          sidebarCandidates.find((btn) => btn.querySelector('.bg-\\[\\#E5B869\\]')) ||
          findNearestCandidate(activeEl, sidebarCandidates, 'left') ||
          sidebarCandidates[0];
        applyFocus(activeNavBtn);
        return true;
      }
    }

    return false;
  }

  // General spatial navigation (modals, player header, LoginView, etc.)
  const nextTarget = findNearestCandidate(activeEl, candidates, direction);
  if (nextTarget) {
    applyFocus(nextTarget);
    return true;
  }

  return false;
}

function getActiveVideoElement(): HTMLVideoElement | null {
  const videos = Array.from(document.querySelectorAll<HTMLVideoElement>('video'));
  for (let i = videos.length - 1; i >= 0; i -= 1) {
    if (isElementVisible(videos[i])) return videos[i];
  }
  return null;
}

function handleMediaAction(action: TvMediaAction, options: TvRemoteNavOptions): boolean {
  if (options.onMediaAction?.(action) === true) {
    return true;
  }

  const evt = new CustomEvent<{ action: TvMediaAction }>('cas:tv-media-action', {
    detail: { action },
    cancelable: true,
  });
  if (!window.dispatchEvent(evt)) {
    return true;
  }

  const video = getActiveVideoElement();
  if (!video) return false;

  const seekStep = options.mediaSeekSeconds ?? 15;
  switch (action) {
    case 'playPause':
      if (video.paused) {
        void video.play().catch(() => undefined);
      } else {
        video.pause();
      }
      return true;
    case 'play':
      void video.play().catch(() => undefined);
      return true;
    case 'pause':
      video.pause();
      return true;
    case 'stop':
      video.pause();
      return handleBackAction(options);
    case 'fastForward':
      video.currentTime = Math.min(
        Number.isFinite(video.duration) ? video.duration : video.currentTime + seekStep,
        video.currentTime + seekStep
      );
      return true;
    case 'rewind':
      video.currentTime = Math.max(0, video.currentTime - seekStep);
      return true;
    case 'trackNext':
      video.currentTime = Math.min(
        Number.isFinite(video.duration) ? video.duration : video.currentTime + 60,
        video.currentTime + 60
      );
      return true;
    case 'trackPrevious':
      video.currentTime = Math.max(0, video.currentTime - 60);
      return true;
    default:
      return false;
  }
}

function handleBackAction(options: TvRemoteNavOptions): boolean {
  if (options.onBack?.() === true) {
    return true;
  }

  // 1. Exit browser/player fullscreen first
  if (document.fullscreenElement) {
    void document.exitFullscreen().catch(() => undefined);
    return true;
  }

  // 2. Built-in player open -> click its Return button so stop progress & HLS teardown run cleanly
  if (activePlayback.value) {
    const scope = getActiveFocusScope();
    const closeBtn = scope.querySelector<HTMLButtonElement>('header button[title="返回"], header button');
    if (closeBtn) {
      closeBtn.click();
      return true;
    }
    return false;
  }

  // 3. Line switcher modal open
  if (showLineModal.value) {
    showLineModal.value = false;
    return true;
  }

  // 4. Any other custom modal with explicit close trigger
  const scope = getActiveFocusScope();
  if (scope !== document.body && scope.id !== 'app') {
    const closeTrigger = scope.querySelector<HTMLElement>(
      '[data-tv-close], button[aria-label="关闭"], button[title="关闭"]'
    );
    if (closeTrigger) {
      closeTrigger.click();
      return true;
    }
  }

  // 5. Detail view -> return to previous tab
  if (detailItemId.value) {
    closeItemDetail();
    return true;
  }

  // 6. Sub-tab -> return to Home
  if (currentTab.value !== 'home') {
    navigateTab('home');
    return true;
  }

  // 7. Root Home screen on native Android TV / Android -> double-back to exit
  if (window.CasTvHost?.exitApp) {
    const now = Date.now();
    if (now - lastBackExitPromptAt <= DOUBLE_BACK_EXIT_WINDOW_MS) {
      window.CasTvHost.exitApp();
      return true;
    }
    lastBackExitPromptAt = now;
    pushToast('info', '再按一次返回键退出应用');
    return true;
  }

  return false;
}

function normalizeRemoteKey(key: string, keyCode?: number): string {
  switch (key) {
    case 'ArrowUp':
    case 'Up':
    case 'DPAD_UP':
      return 'ArrowUp';
    case 'ArrowDown':
    case 'Down':
    case 'DPAD_DOWN':
      return 'ArrowDown';
    case 'ArrowLeft':
    case 'Left':
    case 'DPAD_LEFT':
      return 'ArrowLeft';
    case 'ArrowRight':
    case 'Right':
    case 'DPAD_RIGHT':
      return 'ArrowRight';
    case 'Enter':
    case 'DPAD_CENTER':
    case 'Select':
    case 'NumpadEnter':
      return 'Enter';
    case 'Escape':
    case 'GoBack':
    case 'BrowserBack':
    case 'XF86Back':
    case 'AndroidBack':
      return 'GoBack';
    case 'Backspace':
      return 'Backspace';
    case 'MediaPlayPause':
      return 'MediaPlayPause';
    case 'MediaPlay':
      return 'MediaPlay';
    case 'MediaPause':
      return 'MediaPause';
    case 'MediaStop':
      return 'MediaStop';
    case 'MediaFastForward':
    case 'FastForward':
      return 'MediaFastForward';
    case 'MediaRewind':
    case 'Rewind':
      return 'MediaRewind';
    case 'MediaTrackNext':
    case 'ChannelUp':
      return 'MediaTrackNext';
    case 'MediaTrackPrevious':
    case 'ChannelDown':
      return 'MediaTrackPrevious';
    case 'ContextMenu':
      return 'ContextMenu';
    default:
      break;
  }

  // Fallback for older Android WebViews & Smart TV browsers that emit Unidentified with numeric keyCode
  switch (keyCode) {
    case 19:
    case 38:
      return 'ArrowUp';
    case 20:
    case 40:
      return 'ArrowDown';
    case 21:
    case 37:
      return 'ArrowLeft';
    case 22:
    case 39:
      return 'ArrowRight';
    case 13:
    case 23:
    case 66:
      return 'Enter';
    case 4:
    case 27:
    case 461:
    case 10009:
      return 'GoBack';
    case 8:
      return 'Backspace';
    case 85:
    case 179:
      return 'MediaPlayPause';
    case 126:
      return 'MediaPlay';
    case 127:
      return 'MediaPause';
    case 86:
      return 'MediaStop';
    case 90:
    case 228:
      return 'MediaFastForward';
    case 89:
    case 227:
      return 'MediaRewind';
    case 87:
    case 176:
      return 'MediaTrackNext';
    case 88:
    case 177:
      return 'MediaTrackPrevious';
    case 82:
      return 'ContextMenu';
    default:
      return key;
  }
}

function shouldAllowNativeTextNavigation(
  el: HTMLInputElement | HTMLTextAreaElement,
  normalizedKey: string
): boolean {
  if (normalizedKey === 'Backspace' || normalizedKey === 'Enter') {
    return true;
  }
  const len = el.value.length;
  const start = el.selectionStart ?? len;
  const end = el.selectionEnd ?? len;

  if (normalizedKey === 'ArrowLeft') {
    return start > 0 || start !== end;
  }
  if (normalizedKey === 'ArrowRight') {
    return end < len || start !== end;
  }
  if (el instanceof HTMLTextAreaElement && (normalizedKey === 'ArrowUp' || normalizedKey === 'ArrowDown')) {
    return el.value.includes('\n');
  }
  return false;
}

function dispatchRemoteAction(
  normalizedKey: string,
  options: TvRemoteNavOptions,
  fromNativeBridge: boolean,
  originalEvent?: KeyboardEvent
): boolean {
  // Auto-enable TV mode on first hardware D-Pad event unless user explicitly forced it off
  if (
    fromNativeBridge &&
    !isTvMode.value &&
    readStoredTvMode() !== false &&
    ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(normalizedKey)
  ) {
    isTvMode.value = true;
    applyTvModeDocumentClass(true);
  }

  // 1. Media keys work globally regardless of TV mode
  switch (normalizedKey) {
    case 'MediaPlayPause':
      return handleMediaAction('playPause', options);
    case 'MediaPlay':
      return handleMediaAction('play', options);
    case 'MediaPause':
      return handleMediaAction('pause', options);
    case 'MediaStop':
      return handleMediaAction('stop', options);
    case 'MediaFastForward':
      return handleMediaAction('fastForward', options);
    case 'MediaRewind':
      return handleMediaAction('rewind', options);
    case 'MediaTrackNext':
      return handleMediaAction('trackNext', options);
    case 'MediaTrackPrevious':
      return handleMediaAction('trackPrevious', options);
    default:
      break;
  }

  // 2. ContextMenu (TV remote Menu button) -> quick toggle Line Switcher when authenticated
  if (normalizedKey === 'ContextMenu' && !activePlayback.value) {
    showLineModal.value = !showLineModal.value;
    return true;
  }

  const activeEl = document.activeElement as HTMLElement | null;
  const typingInTextField = isTextInputElement(activeEl);

  // 3. Back / Escape / Backspace navigation
  if (normalizedKey === 'GoBack' || (normalizedKey === 'Backspace' && !typingInTextField)) {
    // Allow normal desktop Escape in CinemaPlayerModal unless coming from TV remote / Backspace / GoBack
    if (!isTvMode.value && !fromNativeBridge && normalizedKey === 'Backspace') {
      return false;
    }
    return handleBackAction(options);
  }

  // Only take over directional D-Pad & Select navigation when TV mode is active or event came from native TV bridge
  if (!isTvMode.value && !fromNativeBridge) {
    return false;
  }

  // 4. Text field handling: keep native typing/caret movement inside text inputs, open IME on OK from TV remote
  if (typingInTextField && activeEl) {
    if (normalizedKey === 'Enter' && fromNativeBridge) {
      window.CasTvHost?.showKeyboard?.();
      return true;
    }
    if (shouldAllowNativeTextNavigation(activeEl, normalizedKey)) {
      return false;
    }
  }

  // 5. Active built-in player coordination:
  //    - If focus is currently on <video> (or body inside player), Left/Right seek video, Enter toggles play/pause, Up jumps to player toolbar
  //    - If focus is on a player toolbar button, Left/Right/Up/Down navigate buttons WITHOUT seeking video; Down from toolbar returns focus to <video>
  if (activePlayback.value) {
    const video = getActiveVideoElement();
    const focusedOnVideo = Boolean(video && (activeEl === video || activeEl === document.body));

    if (focusedOnVideo && video) {
      const step = options.arrowSeekSeconds ?? 10;
      if (normalizedKey === 'ArrowRight') {
        video.currentTime = Math.min(
          Number.isFinite(video.duration) ? video.duration : video.currentTime + step,
          video.currentTime + step
        );
        return true;
      }
      if (normalizedKey === 'ArrowLeft') {
        video.currentTime = Math.max(0, video.currentTime - step);
        return true;
      }
      if (normalizedKey === 'Enter') {
        if (video.paused) void video.play().catch(() => undefined);
        else video.pause();
        return true;
      }
      if (normalizedKey === 'ArrowUp') {
        const scope = getActiveFocusScope();
        const headerBtn = scope.querySelector<HTMLElement>('header button');
        if (headerBtn) {
          applyFocus(headerBtn);
          return true;
        }
      }
      return false;
    }

    if (normalizedKey === 'ArrowDown' && video) {
      const moved = moveSpatialFocus('down');
      if (!moved) {
        applyFocus(video, false);
      }
      return true;
    }
  }

  // 6. Directional spatial navigation
  if (normalizedKey === 'ArrowUp') return moveSpatialFocus('up');
  if (normalizedKey === 'ArrowDown') return moveSpatialFocus('down');
  if (normalizedKey === 'ArrowLeft') return moveSpatialFocus('left');
  if (normalizedKey === 'ArrowRight') return moveSpatialFocus('right');

  // 7. OK / Enter / DPAD_CENTER activation
  if (normalizedKey === 'Enter') {
    const target = ensureFocusInActiveScope();
    if (!target) return false;

    if (isTextInputElement(target)) {
      target.focus();
      window.CasTvHost?.showKeyboard?.();
      return true;
    }

    // For native <button>/<a> from a real keyboard Enter event, let native activation run unless it's a custom div card or native bridge call
    const isNativeClickable = target.tagName === 'BUTTON' || target.tagName === 'A';
    if (!fromNativeBridge && originalEvent && isNativeClickable) {
      return false;
    }

    target.click();
    return true;
  }

  return false;
}

/**
 * Installs global D-Pad spatial navigation, Android TV auto-detection, modal focus trapping,
 * and remote media key handling. Returns a cleanup function suitable for onBeforeUnmount().
 */
export function installTvRemoteNav(options: TvRemoteNavOptions = {}): () => void {
  if (activeUninstall) {
    activeUninstall();
    activeUninstall = null;
  }

  isTvMode.value = detectTvEnvironment();
  applyTvModeDocumentClass(isTvMode.value);

  const handleKeyDown = (event: KeyboardEvent): void => {
    if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;
    const normalized = normalizeRemoteKey(event.key, event.keyCode);
    const handled = dispatchRemoteAction(normalized, options, false, event);
    if (handled) {
      event.preventDefault();
      event.stopPropagation();
      event.stopImmediatePropagation();
    }
  };

  const handleFocusIn = (event: FocusEvent): void => {
    if (!isTvMode.value) return;
    const target = event.target;
    if (target instanceof HTMLElement && target !== document.body) {
      if (activeFocusedEl && activeFocusedEl !== target) {
        activeFocusedEl.classList.remove(FOCUSED_CLASS_NAME);
      }
      target.classList.add(FOCUSED_CLASS_NAME);
      activeFocusedEl = target;
    }
  };

  const handlePointerDown = (): void => {
    // Keep pointer interaction crisp without lingering TV focus halo on non-TV devices
    if (!isTvMode.value) {
      clearFocusedMarker();
    }
  };

  const handleNativeTvDetected = (): void => {
    if (readStoredTvMode() === false || readQueryTvOverride() === false) return;
    isTvMode.value = true;
    applyTvModeDocumentClass(true);
    void nextTick(() => {
      ensureFocusInActiveScope();
    });
  };

  // Expose native Android MainActivity.tv.java hook for zero-drop hardware remote keys
  window.__casOnNativeTvKey = (rawKey: string): boolean => {
    const normalized = normalizeRemoteKey(rawKey);
    return dispatchRemoteAction(normalized, options, true);
  };

  window.addEventListener('keydown', handleKeyDown, { capture: true });
  document.addEventListener('focusin', handleFocusIn, { capture: true });
  window.addEventListener('pointerdown', handlePointerDown, { passive: true });
  window.addEventListener('cas:tv-detected', handleNativeTvDetected);

  // Automatically re-seat focus inside newly opened modals, detail views, or switched tabs
  const stopHandles: WatchStopHandle[] = [
    watch(isTvMode, (enabled) => {
      applyTvModeDocumentClass(enabled);
      if (enabled) {
        void nextTick(() => {
          ensureFocusInActiveScope();
        });
      }
    }),
    watch([currentTab, detailItemId, showLineModal, activePlayback], () => {
      if (!isTvMode.value) return;
      void nextTick(() => {
        window.requestAnimationFrame(() => {
          ensureFocusInActiveScope();
        });
      });
    }),
  ];

  if (isTvMode.value) {
    void nextTick(() => {
      window.requestAnimationFrame(() => {
        ensureFocusInActiveScope();
      });
    });
  }

  const uninstall = (): void => {
    window.removeEventListener('keydown', handleKeyDown, { capture: true });
    document.removeEventListener('focusin', handleFocusIn, { capture: true });
    window.removeEventListener('pointerdown', handlePointerDown);
    window.removeEventListener('cas:tv-detected', handleNativeTvDetected);
    stopHandles.forEach((stop) => stop());
    if (window.__casOnNativeTvKey) {
      delete window.__casOnNativeTvKey;
    }
    clearFocusedMarker();
    if (activeUninstall === uninstall) {
      activeUninstall = null;
    }
  };

  activeUninstall = uninstall;
  return uninstall;
}
