<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { Check, Film, Heart, Play, Star } from 'lucide-vue-next';
import { authContext } from '@/stores/appState';
import { formatProgressPercent, getItemBackdropUrl, getItemPosterUrl } from '@/services/emby';
import { extractMediaBadges } from '@/services/embyExtras';
import type { EmbyItem } from '@/types/media';

type SpecBadgeKind = '4K' | 'DV' | 'HDR';

const props = withDefaults(
  defineProps<{
    item: EmbyItem;
    landscape?: boolean;
    showRemaining?: boolean;
  }>(),
  {
    landscape: false,
    showRemaining: false,
  }
);

const emit = defineEmits<{
  (e: 'select', item: EmbyItem): void;
  (e: 'quickPlay', item: EmbyItem): void;
}>();

const imgBroken = ref(false);

const imageUrl = computed(() => {
  const ctx = authContext.value;
  if (!ctx) return '';
  return props.landscape
    ? getItemBackdropUrl(ctx, props.item, 640)
    : getItemPosterUrl(ctx, props.item, 420);
});

watch(imageUrl, () => {
  imgBroken.value = false;
});

const progressPct = computed(() => formatProgressPercent(props.item));

const hasProgressBar = computed(() => progressPct.value > 0 && progressPct.value < 98);

const remainingMinutes = computed<number>(() => {
  const total = props.item.RunTimeTicks || 0;
  const pos = props.item.UserData?.PlaybackPositionTicks || 0;
  if (total <= 0 || pos <= 0 || pos >= total) return 0;
  const remainTicks = total - pos;
  if (remainTicks < 300_000_000) return 0;
  return Math.max(1, Math.round(remainTicks / 600_000_000));
});

const showRemainingBadge = computed(
  () => (props.landscape || props.showRemaining) && remainingMinutes.value > 0 && hasProgressBar.value
);

const hasBottomOverlay = computed(
  () => Boolean(props.item.CommunityRating) || showRemainingBadge.value || hasProgressBar.value
);

const specBadges = computed<SpecBadgeKind[]>(() => {
  const info = extractMediaBadges(props.item);
  const pills: SpecBadgeKind[] = [];
  if (info.is4K) pills.push('4K');
  if (info.isDV) {
    pills.push('DV');
  } else if (info.isHDR) {
    pills.push('HDR');
  }
  return pills.slice(0, 2);
});

const unplayedCount = computed<number>(() => {
  if (props.item.UserData?.Played) return 0;
  const count = props.item.UserData?.UnplayedItemCount;
  return typeof count === 'number' && count > 0 ? count : 0;
});

const isFavorite = computed(() => Boolean(props.item.UserData?.IsFavorite));

const subtitleLine = computed(() => {
  if (props.item.Type === 'Episode' && props.item.SeriesName) {
    const s = props.item.ParentIndexNumber !== undefined ? `第${props.item.ParentIndexNumber}季` : '';
    const e = props.item.IndexNumber !== undefined ? `第${props.item.IndexNumber}集` : '';
    return `${props.item.SeriesName} ${s}${e}`.trim();
  }
  if (props.item.Type === 'BoxSet') {
    return props.item.ChildCount ? `合集 · 共 ${props.item.ChildCount} 部` : '精选合集';
  }
  const bits: string[] = [];
  if (props.item.ProductionYear) bits.push(String(props.item.ProductionYear));
  if (props.item.Type === 'Series') bits.push('剧集');
  else if (props.item.Type === 'Movie') bits.push('电影');
  return bits.join(' · ');
});

const displayTitle = computed(() => {
  if (props.item.Type === 'Episode' && props.item.SeriesName) {
    return props.item.Name || props.item.SeriesName;
  }
  return props.item.Name;
});
</script>

<template>
  <div
    role="button"
    tabindex="0"
    class="poster-card group relative flex cursor-pointer flex-col text-left transition-transform duration-200 ease-[cubic-bezier(0.22,1,0.36,1)] hover:-translate-y-1 active:scale-[0.975] focus-visible:outline-none"
    @click="emit('select', item)"
    @keydown.enter.prevent="emit('select', item)"
    @keydown.space.prevent="emit('select', item)"
  >
    <div
      class="poster-frame relative overflow-hidden rounded-[16px] transition-[border-color,box-shadow] duration-200"
      :class="landscape ? 'aspect-video' : 'aspect-[2/3]'"
    >
      <img
        v-if="imageUrl && !imgBroken"
        :src="imageUrl"
        :alt="displayTitle"
        loading="lazy"
        class="h-full w-full object-cover transition-[transform,filter] duration-300 ease-out group-hover:scale-[1.035] group-hover:brightness-[1.04]"
        @error="imgBroken = true"
      />
      <div
        v-else
        class="poster-fallback flex h-full w-full flex-col items-center justify-center gap-2 bg-[#12151C] px-3 text-center text-[#6F7687]"
      >
        <Film class="h-7 w-7 text-[#E5B869]/55" :stroke-width="1.5" />
        <span class="line-clamp-2 text-xs text-[#8C93A4]">{{ displayTitle }}</span>
      </div>

      <!-- Subtle bottom scrim for bottom badges legibility over bright artwork -->
      <div
        v-if="hasBottomOverlay"
        data-cinema-dark="true"
        class="pointer-events-none absolute inset-x-0 bottom-0 h-16 bg-gradient-to-t from-black/58 via-black/18 to-transparent"
      />

      <!-- Subtle inner glass specular rim -->
      <div
        data-cinema-dark="true"
        class="pointer-events-none absolute inset-0 rounded-[16px] ring-1 ring-inset ring-white/[0.12] transition-colors duration-200 group-hover:ring-[#E5B869]/45"
      />

      <!-- Quiet hover quick-play overlay -->
      <div
        data-cinema-dark="true"
        class="absolute inset-0 flex items-center justify-center bg-black/32 opacity-0 backdrop-blur-[2px] transition-opacity duration-200 group-hover:opacity-100"
      >
        <button
          type="button"
          class="flex h-11 w-11 items-center justify-center rounded-full bg-[#E5B869] text-[#0A0C10] shadow-[0_8px_22px_rgba(0,0,0,0.45),inset_0_1px_0_rgba(255,255,255,0.45)] ring-4 ring-white/15 transition-transform duration-150 hover:scale-105 active:scale-95"
          :title="item.Type === 'BoxSet' ? '查看合集' : '立即播放'"
          @click.stop="emit('quickPlay', item)"
        >
          <Play class="ml-0.5 h-4 w-4 fill-current" />
        </button>
      </div>

      <!-- Top-left crisp translucent glass video spec micro-badges (max 2) -->
      <div
        v-if="specBadges.length > 0"
        data-cinema-dark="true"
        class="pointer-events-none absolute left-2 top-2 flex items-center gap-1"
      >
        <span
          v-for="badge in specBadges"
          :key="badge"
          class="poster-glass-badge rounded-[7px] px-1.5 py-[2px] text-[10px] font-semibold leading-tight tracking-wide"
          :class="
            badge === 'DV'
              ? 'poster-badge-dv'
              : badge === 'HDR'
                ? 'poster-badge-hdr'
                : 'poster-badge-4k'
          "
        >
          {{ badge }}
        </span>
      </div>

      <!-- Top-right status cluster: favorite heart + watched check / unplayed count -->
      <div
        v-if="isFavorite || item.UserData?.Played || unplayedCount > 0"
        data-cinema-dark="true"
        class="pointer-events-none absolute right-2 top-2 flex items-center gap-1"
      >
        <span
          v-if="isFavorite"
          class="poster-glass-badge flex h-6 w-6 items-center justify-center rounded-full text-[#FF8C91]"
          title="已收藏"
        >
          <Heart class="h-3 w-3 fill-current" />
        </span>

        <span
          v-if="item.UserData?.Played"
          class="flex h-6 w-6 items-center justify-center rounded-full border border-[#6EE7B7]/45 bg-[#22C55E]/90 text-[#051811] shadow-sm backdrop-blur-md"
          title="已看完"
        >
          <Check class="h-3 w-3 stroke-[2.6]" />
        </span>
        <span
          v-else-if="unplayedCount > 0"
          class="flex h-6 min-w-[24px] items-center justify-center rounded-full border border-[#F8DFAA]/45 bg-[#E5B869]/95 px-1.5 text-[10.5px] font-bold text-[#0A0C10] shadow-sm backdrop-blur-md tabular-nums"
          :title="`还有 ${unplayedCount} 集未看`"
        >
          {{ unplayedCount > 99 ? '99+' : unplayedCount }}
        </span>
      </div>

      <!-- Bottom-left translucent glass rating badge -->
      <div
        v-if="item.CommunityRating"
        data-cinema-dark="true"
        class="poster-glass-badge pointer-events-none absolute left-2 flex items-center gap-1 rounded-[8px] px-1.5 py-[2.5px] text-[11px] font-semibold text-[#F7DC9F] tabular-nums"
        :class="hasProgressBar ? 'bottom-3' : 'bottom-2'"
      >
        <Star class="h-2.5 w-2.5 fill-[#E5B869] text-[#E5B869]" />
        <span>{{ item.CommunityRating.toFixed(1) }}</span>
      </div>

      <!-- Bottom-right translucent glass remaining minutes badge on resume cards -->
      <div
        v-if="showRemainingBadge"
        data-cinema-dark="true"
        class="poster-glass-badge pointer-events-none absolute bottom-3 right-2 rounded-[8px] px-2 py-[2.5px] text-[10.5px] font-medium text-[#F1F3F8] tabular-nums"
      >
        剩 {{ remainingMinutes }} 分钟
      </div>

      <!-- Resume progress bar -->
      <div
        v-if="hasProgressBar"
        data-cinema-dark="true"
        class="absolute inset-x-0 bottom-0 h-[3.5px] bg-black/55 backdrop-blur-sm"
      >
        <div
          class="h-full rounded-r-full bg-gradient-to-r from-[#E5B869] to-[#F5D89B]"
          :style="{ width: `${progressPct}%` }"
        />
      </div>
    </div>

    <div class="mt-2.5 px-0.5">
      <p
        class="truncate text-[13.5px] font-semibold leading-snug tracking-[-0.01em] text-[#EEF0F5] transition-colors group-hover:text-[#F3D396]"
      >
        {{ displayTitle }}
      </p>
      <p v-if="subtitleLine" class="mt-0.5 truncate text-[12px] text-[#7E8597] tabular-nums">
        {{ subtitleLine }}
      </p>
    </div>
  </div>
</template>

<style scoped>
.poster-frame {
  background-color: #12151c;
  border: 1px solid rgba(255, 255, 255, 0.08);
  box-shadow: 0 10px 26px -16px rgba(0, 0, 0, 0.65);
}

.poster-card:hover .poster-frame,
.poster-card:focus-visible .poster-frame {
  border-color: rgba(229, 184, 105, 0.52);
  box-shadow: 0 18px 34px -16px rgba(0, 0, 0, 0.78);
}

:global(html.light) .poster-frame {
  background-color: #ffffff;
  border: 1px solid rgba(28, 25, 23, 0.09);
  box-shadow:
    0 10px 24px -14px rgba(28, 25, 23, 0.22),
    0 2px 6px rgba(28, 25, 23, 0.06);
}

:global(html.light) .poster-card:hover .poster-frame,
:global(html.light) .poster-card:focus-visible .poster-frame {
  border-color: rgba(184, 132, 50, 0.65);
  box-shadow:
    0 18px 34px -14px rgba(28, 25, 23, 0.28),
    0 4px 10px rgba(28, 25, 23, 0.08);
}

.poster-glass-badge {
  background: rgba(10, 13, 20, 0.66);
  border: 1px solid rgba(255, 255, 255, 0.2);
  backdrop-filter: blur(12px) saturate(160%);
  -webkit-backdrop-filter: blur(12px) saturate(160%);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.22),
    0 2px 10px rgba(0, 0, 0, 0.34);
}

.poster-badge-4k {
  color: #f6f8fc;
}

.poster-badge-dv {
  background: rgba(18, 14, 9, 0.72);
  border-color: rgba(229, 184, 105, 0.56);
  color: #f7dc9f;
}

.poster-badge-hdr {
  background: rgba(18, 14, 9, 0.68);
  border-color: rgba(229, 184, 105, 0.42);
  color: #efc678;
}
</style>
