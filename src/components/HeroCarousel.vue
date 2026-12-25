<script setup lang="ts">
import { computed, onBeforeUnmount, reactive, ref, watch } from 'vue';
import { ChevronLeft, ChevronRight, Heart, Info, Play, Star } from 'lucide-vue-next';
import { activeProfileId, authContext, lineRevision, pushToast } from '@/stores/appState';
import { formatRuntimeTicks, getItemBackdropUrl } from '@/services/emby';
import { extractMediaBadges, toggleFavoriteItem } from '@/services/embyExtras';
import type { EmbyItem } from '@/types/media';

const AUTO_ADVANCE_MS = 6500;
const SWIPE_THRESHOLD_PX = 42;

const props = defineProps<{
  items: EmbyItem[];
}>();

const emit = defineEmits<{
  (e: 'play', item: EmbyItem): void;
  (e: 'select', item: EmbyItem): void;
  (e: 'detail', item: EmbyItem): void;
  (e: 'favoriteChange', item: EmbyItem, isFavorite: boolean): void;
  (e: 'activeItemChange', item: EmbyItem | null): void;
}>();

const activeIndex = ref(0);
const isHovered = ref(false);
const isFocusedInside = ref(false);
const isTouching = ref(false);
const brokenBackdrops = reactive<Record<string, boolean>>({});
const favoriteOverrides = reactive<Record<string, boolean>>({});
const favoritePending = reactive<Record<string, boolean>>({});

let autoTimer: number | null = null;
let touchStartX = 0;
let touchStartY = 0;

const slides = computed<EmbyItem[]>(() => props.items.slice(0, 5));

const activeItem = computed<EmbyItem | null>(() => {
  if (slides.value.length === 0) return null;
  return slides.value[activeIndex.value] || slides.value[0] || null;
});

function backdropUrlFor(item: EmbyItem): string {
  const ctx = authContext.value;
  if (!ctx) return '';
  return getItemBackdropUrl(ctx, item, 1440);
}

const activeSpecPills = computed<Array<{ key: string; label: string; tone: 'dv' | 'hdr' | '4k' }>>(
  () => {
    const cur = activeItem.value;
    if (!cur) return [];
    const badges = extractMediaBadges(cur);
    const pills: Array<{ key: string; label: string; tone: 'dv' | 'hdr' | '4k' }> = [];
    if (badges.is4K) {
      pills.push({ key: '4k', label: badges.resolutionLabel || '4K', tone: '4k' });
    }
    if (badges.isDV) {
      pills.push({ key: 'dv', label: '杜比视界', tone: 'dv' });
    } else if (badges.isHDR) {
      pills.push({ key: 'hdr', label: 'HDR', tone: 'hdr' });
    }
    return pills;
  }
);

const isActiveFavorite = computed<boolean>(() => {
  const cur = activeItem.value;
  if (!cur) return false;
  if (cur.Id in favoriteOverrides) {
    return favoriteOverrides[cur.Id];
  }
  return Boolean(cur.UserData?.IsFavorite);
});

const isFavoriteBusy = computed<boolean>(() => {
  const cur = activeItem.value;
  return cur ? Boolean(favoritePending[cur.Id]) : false;
});

function clearAutoTimer(): void {
  if (autoTimer !== null) {
    window.clearInterval(autoTimer);
    autoTimer = null;
  }
}

function restartAutoTimer(): void {
  clearAutoTimer();
  if (slides.value.length <= 1 || isHovered.value || isFocusedInside.value || isTouching.value) {
    return;
  }
  autoTimer = window.setInterval(() => {
    if (slides.value.length <= 1) return;
    activeIndex.value = (activeIndex.value + 1) % slides.value.length;
  }, AUTO_ADVANCE_MS);
}

function goToSlide(index: number): void {
  const len = slides.value.length;
  if (len === 0) return;
  activeIndex.value = ((index % len) + len) % len;
  restartAutoTimer();
}

function goPrev(): void {
  goToSlide(activeIndex.value - 1);
}

function goNext(): void {
  goToSlide(activeIndex.value + 1);
}

function handleMouseEnter(): void {
  isHovered.value = true;
  clearAutoTimer();
}

function handleMouseLeave(): void {
  isHovered.value = false;
  restartAutoTimer();
}

function handleFocusIn(): void {
  isFocusedInside.value = true;
  clearAutoTimer();
}

function handleFocusOut(evt: FocusEvent): void {
  const container = evt.currentTarget as HTMLElement | null;
  const next = evt.relatedTarget as Node | null;
  if (container && next && container.contains(next)) {
    return;
  }
  isFocusedInside.value = false;
  restartAutoTimer();
}

function handleTouchStart(evt: TouchEvent): void {
  if (evt.touches.length !== 1) return;
  const touch = evt.touches[0];
  touchStartX = touch.clientX;
  touchStartY = touch.clientY;
  isTouching.value = true;
  clearAutoTimer();
}

function handleTouchEnd(evt: TouchEvent): void {
  if (!isTouching.value) return;
  isTouching.value = false;
  const touch = evt.changedTouches[0];
  if (touch && slides.value.length > 1) {
    const dx = touch.clientX - touchStartX;
    const dy = touch.clientY - touchStartY;
    if (Math.abs(dx) >= SWIPE_THRESHOLD_PX && Math.abs(dx) > Math.abs(dy) * 1.2) {
      if (dx < 0) {
        goNext();
      } else {
        goPrev();
      }
      return;
    }
  }
  restartAutoTimer();
}

function handleTouchCancel(): void {
  if (!isTouching.value) return;
  isTouching.value = false;
  restartAutoTimer();
}

function handleOpenDetail(item: EmbyItem): void {
  emit('select', item);
  emit('detail', item);
}

async function handleToggleFavorite(): Promise<void> {
  const cur = activeItem.value;
  const ctx = authContext.value;
  if (!cur || !ctx || favoritePending[cur.Id]) return;

  const targetFav = !isActiveFavorite.value;
  favoritePending[cur.Id] = true;

  try {
    const ok = await toggleFavoriteItem(ctx, cur.Id, targetFav);
    if (!ok) {
      pushToast('error', '更新收藏状态失败，请稍后重试');
      return;
    }
    favoriteOverrides[cur.Id] = targetFav;
    emit('favoriteChange', cur, targetFav);
    pushToast('success', targetFav ? `已收藏《${cur.Name}》` : `已取消收藏《${cur.Name}》`);
  } catch (err) {
    pushToast('error', err instanceof Error ? err.message : '操作收藏失败，请稍后重试');
  } finally {
    favoritePending[cur.Id] = false;
  }
}

watch(
  () => slides.value.map((s) => s.Id).join(','),
  () => {
    if (activeIndex.value >= slides.value.length) {
      activeIndex.value = 0;
    }
    restartAutoTimer();
  },
  { immediate: true }
);

watch(
  activeItem,
  (item) => {
    emit('activeItemChange', item);
  },
  { immediate: true }
);

watch([activeProfileId, lineRevision], () => {
  for (const key of Object.keys(brokenBackdrops)) {
    delete brokenBackdrops[key];
  }
  for (const key of Object.keys(favoriteOverrides)) {
    delete favoriteOverrides[key];
  }
});

onBeforeUnmount(() => {
  clearAutoTimer();
});

defineExpose({
  activeItem,
  activeIndex,
  goNext,
  goPrev,
  goToSlide,
});
</script>

<template>
  <section
    v-if="activeItem"
    class="hero-banner hero-stage group/hero relative w-full overflow-hidden rounded-b-[28px] md:rounded-[28px]"
    @mouseenter="handleMouseEnter"
    @mouseleave="handleMouseLeave"
    @focusin="handleFocusIn"
    @focusout="handleFocusOut"
    @touchstart.passive="handleTouchStart"
    @touchend.passive="handleTouchEnd"
    @touchcancel.passive="handleTouchCancel"
  >
    <div
      class="relative flex min-h-[470px] w-full flex-col justify-end pt-[calc(4.75rem+env(safe-area-inset-top))] sm:min-h-[500px] md:min-h-[440px] md:pt-8 lg:min-h-[468px]"
    >
      <!-- Full-bleed crossfade poster / backdrop canvas -->
      <div
        data-cinema-dark="true"
        class="pointer-events-none absolute inset-0 overflow-hidden bg-[#0E1118]"
      >
        <template v-for="(slide, idx) in slides" :key="slide.Id">
          <img
            v-if="backdropUrlFor(slide) && !brokenBackdrops[slide.Id]"
            :src="backdropUrlFor(slide)"
            :alt="slide.Name"
            class="absolute inset-0 h-full w-full object-cover object-[50%_20%] transition-[opacity,transform] duration-700 ease-out sm:object-[50%_24%] md:object-center"
            :class="idx === activeIndex ? 'scale-100 opacity-100' : 'scale-[1.03] opacity-0'"
            @error="brokenBackdrops[slide.Id] = true"
          />
        </template>

        <!-- Whisper-soft top vignette for floating mobile top glass buttons -->
        <div
          class="absolute inset-x-0 top-0 h-32 bg-gradient-to-b from-black/40 via-black/14 to-transparent md:h-24 md:from-black/25"
        />

        <!-- Gentle atmospheric bottom anchor so artwork meets frosted glass seamlessly -->
        <div
          class="absolute inset-x-0 bottom-0 h-56 bg-gradient-to-t from-black/38 via-black/10 to-transparent md:h-44 md:from-black/28"
        />
      </div>

      <!-- Subtle Desktop Hover Prev / Next Glass Circles -->
      <button
        v-if="slides.length > 1"
        type="button"
        data-cinema-dark="true"
        class="hero-arrow-btn absolute left-4 top-1/2 z-20 hidden h-10 w-10 -translate-y-1/2 items-center justify-center rounded-full opacity-0 transition-all duration-200 group-hover/hero:opacity-100 focus-visible:opacity-100 md:flex"
        aria-label="上一部精选"
        title="上一部精选"
        @click="goPrev"
      >
        <ChevronLeft class="h-5 w-5" />
      </button>

      <button
        v-if="slides.length > 1"
        type="button"
        data-cinema-dark="true"
        class="hero-arrow-btn absolute right-4 top-1/2 z-20 hidden h-10 w-10 -translate-y-1/2 items-center justify-center rounded-full opacity-0 transition-all duration-200 group-hover/hero:opacity-100 focus-visible:opacity-100 md:flex"
        aria-label="下一部精选"
        title="下一部精选"
        @click="goNext"
      >
        <ChevronRight class="h-5 w-5" />
      </button>

      <!-- Generous open poster breathing space on mobile so artwork shines unobstructed -->
      <div class="pointer-events-none flex-1 min-h-[126px] sm:min-h-[146px] md:min-h-[72px]" />

      <!-- Bottom 54% Translucent Glass Info Card -->
      <div class="relative z-10 w-full md:px-7 md:pb-7">
        <div
          class="hero-glass-card w-full rounded-t-[26px] px-5 pb-5 pt-[18px] sm:px-6 sm:pb-6 sm:pt-5 md:max-w-[560px] md:rounded-[24px] md:px-6 md:py-5"
        >
          <Transition name="hero-copy" mode="out-in">
            <div :key="activeItem.Id">
              <!-- Meta row + 4K / DV / HDR micro-badges -->
              <div class="flex flex-wrap items-center gap-1.5 text-xs">
                <span
                  v-if="activeItem.CommunityRating"
                  class="hero-rating-chip inline-flex items-center gap-1 rounded-full px-2 py-[2px] font-semibold tabular-nums"
                >
                  <Star class="h-3 w-3 fill-current" />
                  <span>{{ activeItem.CommunityRating.toFixed(1) }}</span>
                </span>

                <span v-if="activeItem.ProductionYear" class="hero-meta-text font-medium tabular-nums">
                  {{ activeItem.ProductionYear }}
                </span>

                <span v-if="activeItem.RunTimeTicks" class="hero-meta-muted tabular-nums">
                  <template v-if="activeItem.ProductionYear">· </template>{{ formatRuntimeTicks(activeItem.RunTimeTicks) }}
                </span>

                <span
                  v-for="(genre, gIdx) in (activeItem.Genres || []).slice(0, 2)"
                  :key="genre"
                  class="hero-meta-muted hidden sm:inline"
                >
                  <template v-if="gIdx > 0 || activeItem.ProductionYear || activeItem.RunTimeTicks">· </template>{{ genre }}
                </span>

                <span
                  v-for="pill in activeSpecPills"
                  :key="pill.key"
                  class="hero-spec-chip rounded-[6px] px-1.5 py-[1.5px] text-[10.5px] font-semibold leading-tight tracking-wide"
                  :class="
                    pill.tone === 'dv'
                      ? 'hero-spec-dv'
                      : pill.tone === 'hdr'
                        ? 'hero-spec-hdr'
                        : 'hero-spec-4k'
                  "
                >
                  {{ pill.label }}
                </span>
              </div>

              <!-- High-Contrast Movie / Series Title -->
              <h1
                class="hero-title mt-2 line-clamp-2 text-[23px] font-bold leading-[1.2] tracking-tight sm:text-[28px] md:text-[32px]"
              >
                {{ activeItem.Name }}
              </h1>

              <!-- 2-line Overview -->
              <p
                v-if="activeItem.Overview"
                class="hero-overview mt-2 line-clamp-2 text-[13px] leading-relaxed sm:text-[13.5px]"
              >
                {{ activeItem.Overview }}
              </p>

              <!-- Primary CTA Row + Minimalist Pagination Dots -->
              <div class="mt-4 flex flex-wrap items-center justify-between gap-x-3 gap-y-3">
                <div class="flex items-center gap-2.5">
                  <!-- SOLID High-Contrast Primary Play Button -->
                  <button
                    type="button"
                    class="hero-play-btn inline-flex h-11 items-center gap-2 rounded-full px-5 text-[13.5px] font-semibold tracking-wide transition-all duration-150 active:scale-[0.97]"
                    @click="emit('play', activeItem)"
                  >
                    <Play class="h-4 w-4 fill-current" />
                    <span>立即播放</span>
                  </button>

                  <!-- Compact Glass Icon Button: Details -->
                  <button
                    type="button"
                    class="hero-icon-btn inline-flex h-11 w-11 items-center justify-center rounded-full transition-all duration-150 active:scale-[0.95]"
                    aria-label="查看详情"
                    title="查看详情"
                    @click="handleOpenDetail(activeItem)"
                  >
                    <Info class="h-[18px] w-[18px]" :stroke-width="2" />
                  </button>

                  <!-- Compact Glass Icon Button: Favorite -->
                  <button
                    type="button"
                    class="hero-icon-btn inline-flex h-11 w-11 items-center justify-center rounded-full transition-all duration-150 active:scale-[0.95]"
                    :class="isActiveFavorite ? 'hero-icon-btn-fav' : ''"
                    :disabled="isFavoriteBusy"
                    :aria-pressed="isActiveFavorite"
                    :aria-label="isActiveFavorite ? '取消收藏' : '加入收藏'"
                    :title="isActiveFavorite ? '取消收藏' : '加入收藏'"
                    @click="handleToggleFavorite"
                  >
                    <Heart
                      class="h-[18px] w-[18px] transition-transform duration-150"
                      :class="isActiveFavorite ? 'scale-105 fill-current' : ''"
                      :stroke-width="2"
                    />
                  </button>
                </div>

                <!-- Minimalist Pagination Dots (5px dot -> 18px champagne gold capsule) -->
                <div
                  v-if="slides.length > 1"
                  class="flex items-center gap-0.5"
                  role="tablist"
                  aria-label="精选轮播切换"
                >
                  <button
                    v-for="(slide, idx) in slides"
                    :key="slide.Id"
                    type="button"
                    role="tab"
                    :aria-selected="idx === activeIndex"
                    :aria-label="`切换到第 ${idx + 1} 部：${slide.Name}`"
                    :title="slide.Name"
                    class="flex items-center justify-center rounded-full px-[3px] py-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#E5B869]"
                    @click="goToSlide(idx)"
                  >
                    <span
                      class="block h-[5px] rounded-full transition-all duration-300 ease-out"
                      :class="
                        idx === activeIndex
                          ? 'hero-dot-active w-[18px]'
                          : 'hero-dot-idle w-[5px]'
                      "
                    />
                  </button>
                </div>
              </div>
            </div>
          </Transition>
        </div>
      </div>
    </div>
  </section>
</template>

<style scoped>
.hero-stage {
  border: none;
  box-shadow: 0 22px 48px -22px rgba(0, 0, 0, 0.7);
}

@media (min-width: 768px) {
  .hero-stage {
    border: 1px solid rgba(255, 255, 255, 0.1);
  }
}

:global(html.light) .hero-stage {
  box-shadow: 0 22px 46px -22px rgba(28, 25, 23, 0.28);
}

@media (min-width: 768px) {
  :global(html.light) .hero-stage {
    border: 1px solid rgba(255, 255, 255, 0.72);
  }
}

/* Bottom 54% Translucent Frosted Glass Card */
.hero-glass-card {
  background: rgba(18, 22, 30, 0.48);
  backdrop-filter: blur(22px) saturate(165%);
  -webkit-backdrop-filter: blur(22px) saturate(165%);
  border-top: 1px solid rgba(255, 255, 255, 0.24);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.22),
    0 -12px 32px -12px rgba(0, 0, 0, 0.35);
}

@media (min-width: 768px) {
  .hero-glass-card {
    border: 1px solid rgba(255, 255, 255, 0.14);
    border-top-color: rgba(255, 255, 255, 0.28);
    box-shadow:
      inset 0 1px 0 rgba(255, 255, 255, 0.24),
      0 24px 48px -18px rgba(0, 0, 0, 0.56);
  }
}

:global(html.light) .hero-glass-card {
  background: rgba(255, 255, 255, 0.54);
  backdrop-filter: blur(22px) saturate(180%);
  -webkit-backdrop-filter: blur(22px) saturate(180%);
  border-top: 1px solid rgba(255, 255, 255, 0.85);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.92),
    0 -10px 28px -12px rgba(28, 25, 23, 0.12);
}

@media (min-width: 768px) {
  :global(html.light) .hero-glass-card {
    border: 1px solid rgba(255, 255, 255, 0.72);
    border-top-color: rgba(255, 255, 255, 0.92);
    box-shadow:
      inset 0 1px 0 rgba(255, 255, 255, 0.95),
      0 20px 44px -16px rgba(28, 25, 23, 0.24);
  }
}

/* Typography tuned for high contrast over both frosted glass themes */
.hero-title {
  color: #f6f8fc;
  text-shadow: 0 1px 10px rgba(0, 0, 0, 0.28);
}

:global(html.light) .hero-title {
  color: #141210;
  text-shadow: 0 1px 0 rgba(255, 255, 255, 0.45);
}

.hero-overview {
  color: rgba(232, 236, 245, 0.88);
}

:global(html.light) .hero-overview {
  color: #24201c;
}

.hero-meta-text {
  color: rgba(240, 243, 250, 0.92);
}

:global(html.light) .hero-meta-text {
  color: #1c1917;
}

.hero-meta-muted {
  color: rgba(214, 220, 232, 0.82);
}

:global(html.light) .hero-meta-muted {
  color: #35302b;
}

/* Rating & Media Spec Micro-Badges */
.hero-rating-chip {
  background: rgba(10, 12, 16, 0.36);
  border: 1px solid rgba(229, 184, 105, 0.38);
  color: #f5d89b;
}

:global(html.light) .hero-rating-chip {
  background: rgba(255, 255, 255, 0.56);
  border: 1px solid rgba(184, 132, 50, 0.38);
  color: #8f5a0d;
}

.hero-spec-4k {
  background: rgba(255, 255, 255, 0.14);
  border: 1px solid rgba(255, 255, 255, 0.24);
  color: #f4f6fa;
}

:global(html.light) .hero-spec-4k {
  background: rgba(28, 25, 23, 0.1);
  border: 1px solid rgba(28, 25, 23, 0.18);
  color: #1c1917;
}

.hero-spec-dv {
  background: rgba(229, 184, 105, 0.2);
  border: 1px solid rgba(229, 184, 105, 0.54);
  color: #f7dc9f;
}

:global(html.light) .hero-spec-dv {
  background: rgba(196, 141, 48, 0.2);
  border: 1px solid rgba(172, 118, 30, 0.44);
  color: #704509;
}

.hero-spec-hdr {
  background: rgba(229, 184, 105, 0.14);
  border: 1px solid rgba(229, 184, 105, 0.42);
  color: #ecc479;
}

:global(html.light) .hero-spec-hdr {
  background: rgba(196, 141, 48, 0.15);
  border: 1px solid rgba(172, 118, 30, 0.36);
  color: #7c4d0c;
}

/* SOLID High-Contrast Primary Play CTA */
.hero-play-btn {
  background: #e5b869;
  color: #0a0c10;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.46),
    0 10px 24px -8px rgba(229, 184, 105, 0.56);
}

.hero-play-btn:hover {
  background: #eec882;
}

.hero-play-btn:focus-visible {
  outline: 2px solid #f5d89b;
  outline-offset: 2px;
}

:global(html.light) .hero-play-btn {
  background: #181614;
  color: #faf8f5;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 10px 24px -8px rgba(24, 22, 20, 0.46);
}

:global(html.light) .hero-play-btn:hover {
  background: #2b2724;
}

:global(html.light) .hero-play-btn:focus-visible {
  outline: 2px solid #b07b22;
  outline-offset: 2px;
}

/* Compact Glass Icon Buttons (Details & Favorite) */
.hero-icon-btn {
  background: rgba(255, 255, 255, 0.14);
  border: 1px solid rgba(255, 255, 255, 0.22);
  color: #f3f5fa;
  backdrop-filter: blur(14px);
  -webkit-backdrop-filter: blur(14px);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.22);
}

.hero-icon-btn:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.22);
  border-color: rgba(255, 255, 255, 0.34);
}

.hero-icon-btn:disabled {
  opacity: 0.48;
  cursor: not-allowed;
}

.hero-icon-btn:focus-visible {
  outline: 2px solid #e5b869;
  outline-offset: 2px;
}

.hero-icon-btn-fav {
  background: rgba(242, 132, 136, 0.22);
  border-color: rgba(242, 132, 136, 0.5);
  color: #ff9498;
}

:global(html.light) .hero-icon-btn {
  background: rgba(255, 255, 255, 0.58);
  border: 1px solid rgba(255, 255, 255, 0.86);
  color: #1c1917;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 4px 12px -4px rgba(28, 25, 23, 0.16);
}

:global(html.light) .hero-icon-btn:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.8);
}

:global(html.light) .hero-icon-btn-fav {
  background: rgba(220, 38, 38, 0.14);
  border-color: rgba(220, 38, 38, 0.36);
  color: #dc2626;
}

/* Desktop Hover Prev / Next Glass Circles */
.hero-arrow-btn {
  background: rgba(12, 15, 22, 0.42);
  border: 1px solid rgba(255, 255, 255, 0.22);
  color: #f4f6fa;
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.24),
    0 10px 24px -8px rgba(0, 0, 0, 0.48);
}

.hero-arrow-btn:hover {
  background: rgba(12, 15, 22, 0.62);
  border-color: rgba(255, 255, 255, 0.36);
  transform: translateY(-50%) scale(1.06);
}

/* Minimalist Pagination Dots */
.hero-dot-active {
  background: #e5b869;
  box-shadow: 0 0 10px rgba(229, 184, 105, 0.55);
}

:global(html.light) .hero-dot-active {
  background: #c88e2b;
  box-shadow: 0 0 8px rgba(200, 142, 43, 0.42);
}

.hero-dot-idle {
  background: rgba(255, 255, 255, 0.42);
}

.hero-dot-idle:hover {
  background: rgba(255, 255, 255, 0.72);
}

:global(html.light) .hero-dot-idle {
  background: rgba(28, 25, 23, 0.28);
}

:global(html.light) .hero-dot-idle:hover {
  background: rgba(28, 25, 23, 0.56);
}

/* Smooth Copy Transition */
.hero-copy-enter-active,
.hero-copy-leave-active {
  transition:
    opacity 240ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 240ms cubic-bezier(0.22, 1, 0.36, 1);
}

.hero-copy-enter-from {
  opacity: 0;
  transform: translateY(6px);
}

.hero-copy-leave-to {
  opacity: 0;
  transform: translateY(-4px);
}
</style>
