<script setup lang="ts">
import { computed, onBeforeUnmount, reactive, ref, watch } from 'vue';
import { ChevronLeft, ChevronRight, Heart, Info, Play, Star } from 'lucide-vue-next';
import { activeProfileId, authContext, lineRevision, pushToast } from '@/stores/appState';
import { formatRuntimeTicks, getItemBackdropUrl } from '@/services/emby';
import { extractMediaBadges, toggleFavoriteItem } from '@/services/embyExtras';
import type { EmbyItem } from '@/types/media';

const AUTO_ADVANCE_MS = 6000;

const props = defineProps<{
  items: EmbyItem[];
}>();

const emit = defineEmits<{
  (e: 'play', item: EmbyItem): void;
  (e: 'select', item: EmbyItem): void;
  (e: 'favoriteChange', item: EmbyItem, isFavorite: boolean): void;
}>();

const activeIndex = ref(0);
const isHovered = ref(false);
const isFocusedInside = ref(false);
const brokenBackdrops = reactive<Record<string, boolean>>({});
const favoriteOverrides = reactive<Record<string, boolean>>({});
const favoritePending = reactive<Record<string, boolean>>({});

let autoTimer: number | null = null;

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
  if (slides.value.length <= 1 || isHovered.value || isFocusedInside.value) {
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
</script>

<template>
  <section
    v-if="activeItem"
    data-cinema-dark="true"
    class="hero-banner relative overflow-hidden rounded-[18px] border border-white/[0.08] bg-[#12151C]"
    @mouseenter="handleMouseEnter"
    @mouseleave="handleMouseLeave"
    @focusin="handleFocusIn"
    @focusout="handleFocusOut"
  >
    <div class="relative flex min-h-[340px] items-end sm:min-h-[410px] lg:min-h-[440px]">
      <!-- Smooth crossfade backdrop layers -->
      <div class="pointer-events-none absolute inset-0 overflow-hidden bg-[#0E1118]">
        <template v-for="(slide, idx) in slides" :key="slide.Id">
          <img
            v-if="backdropUrlFor(slide) && !brokenBackdrops[slide.Id]"
            :src="backdropUrlFor(slide)"
            :alt="slide.Name"
            class="absolute inset-0 h-full w-full object-cover object-center transition-[opacity,transform] duration-700 ease-out"
            :class="idx === activeIndex ? 'scale-100 opacity-68' : 'scale-[1.02] opacity-0'"
            @error="brokenBackdrops[slide.Id] = true"
          />
        </template>
      </div>

      <!-- Cinema gradient scrims -->
      <div
        class="pointer-events-none absolute inset-0 bg-gradient-to-r from-[#0A0C10] via-[#0A0C10]/80 to-[#0A0C10]/15"
      />
      <div
        class="pointer-events-none absolute inset-0 bg-gradient-to-t from-[#0A0C10] via-[#0A0C10]/28 to-transparent"
      />

      <!-- Featured content -->
      <div class="relative z-10 w-full max-w-2xl px-6 pb-16 pt-10 sm:px-9 sm:pb-10 sm:pt-12">
        <Transition name="hero-copy" mode="out-in">
          <div :key="activeItem.Id">
            <!-- Meta row + spec pills -->
            <div class="flex flex-wrap items-center gap-2 text-xs text-[#C8CDD8]">
              <span
                v-if="activeItem.CommunityRating"
                class="inline-flex items-center gap-1 font-semibold text-[#E5B869] tabular-nums"
              >
                <Star class="h-3.5 w-3.5 fill-[#E5B869] text-[#E5B869]" />
                {{ activeItem.CommunityRating.toFixed(1) }}
              </span>
              <span v-if="activeItem.ProductionYear" class="tabular-nums">
                {{ activeItem.ProductionYear }}
              </span>
              <span v-if="activeItem.RunTimeTicks" class="text-[#A0A7B7]">
                {{ formatRuntimeTicks(activeItem.RunTimeTicks) }}
              </span>
              <span
                v-for="genre in (activeItem.Genres || []).slice(0, 3)"
                :key="genre"
                class="text-[#A0A7B7]"
              >
                · {{ genre }}
              </span>

              <!-- 4K / DV / HDR spec pills -->
              <span
                v-for="pill in activeSpecPills"
                :key="pill.key"
                class="rounded-[5px] border px-1.5 py-[1px] text-[10.5px] font-semibold tracking-wide"
                :class="
                  pill.tone === 'dv'
                    ? 'border-[#E5B869]/55 bg-[#E5B869]/18 text-[#F3D396]'
                    : pill.tone === 'hdr'
                      ? 'border-[#E5B869]/40 bg-[#E5B869]/12 text-[#E5B869]'
                      : 'border-white/20 bg-white/[0.1] text-[#EEF0F5]'
                "
              >
                {{ pill.label }}
              </span>
            </div>

            <!-- Title -->
            <h1 class="mt-2.5 text-2xl font-bold tracking-tight text-[#EEF0F5] sm:text-4xl">
              {{ activeItem.Name }}
            </h1>

            <!-- 2-line overview -->
            <p
              v-if="activeItem.Overview"
              class="mt-3 line-clamp-2 max-w-xl text-sm leading-relaxed text-[#C2C7D4]"
            >
              {{ activeItem.Overview }}
            </p>

            <!-- Primary CTA buttons -->
            <div class="mt-6 flex flex-wrap items-center gap-2.5 sm:gap-3">
              <button
                type="button"
                class="gold-btn flex h-10 items-center gap-2 rounded-[10px] px-5 text-sm"
                @click="emit('play', activeItem)"
              >
                <Play class="h-4 w-4 fill-current" />
                <span>立即播放</span>
              </button>

              <button
                type="button"
                class="ghost-btn flex h-10 items-center gap-2 rounded-[10px] px-4 text-sm"
                @click="emit('select', activeItem)"
              >
                <Info class="h-4 w-4" />
                <span>查看详情</span>
              </button>

              <button
                type="button"
                class="ghost-btn flex h-10 items-center gap-1.5 rounded-[10px] px-3.5 text-sm"
                :class="
                  isActiveFavorite ? 'border-[#F28488]/45 bg-[#F28488]/15 text-[#FAD4D6]' : ''
                "
                :disabled="isFavoriteBusy"
                :aria-pressed="isActiveFavorite"
                :title="isActiveFavorite ? '取消收藏' : '加入我的收藏'"
                @click="handleToggleFavorite"
              >
                <Heart
                  class="h-4 w-4 transition-transform duration-150"
                  :class="
                    isActiveFavorite ? 'scale-105 fill-[#F28488] text-[#F28488]' : 'text-[#D6DAE4]'
                  "
                />
                <span>{{ isActiveFavorite ? '已收藏' : '收藏' }}</span>
              </button>
            </div>
          </div>
        </Transition>
      </div>

      <!-- Bottom-right Carousel Controls (Arrows + Clickable Slide Pills) -->
      <div
        v-if="slides.length > 1"
        class="absolute bottom-4 right-4 z-20 flex items-center gap-2 rounded-full border border-white/[0.1] bg-[#0A0C10]/68 px-2.5 py-1.5 backdrop-blur-md sm:bottom-7 sm:right-8"
      >
        <button
          type="button"
          class="flex h-7 w-7 items-center justify-center rounded-full text-[#C8CDD8] transition-colors hover:bg-white/12 hover:text-[#EEF0F5] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#E5B869]"
          aria-label="上一部精选"
          title="上一部精选"
          @click="goPrev"
        >
          <ChevronLeft class="h-4 w-4" />
        </button>

        <div class="flex items-center gap-1.5 px-1" role="tablist" aria-label="精选轮播切换">
          <button
            v-for="(slide, idx) in slides"
            :key="slide.Id"
            type="button"
            role="tab"
            :aria-selected="idx === activeIndex"
            :aria-label="`切换到第 ${idx + 1} 部：${slide.Name}`"
            :title="slide.Name"
            class="h-1.5 rounded-full transition-all duration-300 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#E5B869]"
            :class="idx === activeIndex ? 'w-7 bg-[#E5B869]' : 'w-2 bg-white/32 hover:bg-white/60'"
            @click="goToSlide(idx)"
          />
        </div>

        <button
          type="button"
          class="flex h-7 w-7 items-center justify-center rounded-full text-[#C8CDD8] transition-colors hover:bg-white/12 hover:text-[#EEF0F5] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#E5B869]"
          aria-label="下一部精选"
          title="下一部精选"
          @click="goNext"
        >
          <ChevronRight class="h-4 w-4" />
        </button>
      </div>
    </div>
  </section>
</template>

<style scoped>
.hero-copy-enter-active,
.hero-copy-leave-active {
  transition:
    opacity 260ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 260ms cubic-bezier(0.22, 1, 0.36, 1);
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
