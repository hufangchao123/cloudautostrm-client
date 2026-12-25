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
    class="group relative flex cursor-pointer flex-col text-left transition-transform duration-150 ease-[cubic-bezier(0.22,1,0.36,1)] hover:-translate-y-0.5 focus-visible:outline-none"
    @click="emit('select', item)"
    @keydown.enter.prevent="emit('select', item)"
  >
    <div
      class="relative overflow-hidden rounded-[12px] border border-white/[0.07] bg-[#12151C] transition-colors duration-150 group-hover:border-[#E5B869]/45 group-focus-visible:border-[#E5B869]"
      :class="landscape ? 'aspect-video' : 'aspect-[2/3]'"
    >
      <img
        v-if="imageUrl && !imgBroken"
        :src="imageUrl"
        :alt="displayTitle"
        loading="lazy"
        class="h-full w-full object-cover transition-[opacity,filter] duration-200 group-hover:brightness-105"
        @error="imgBroken = true"
      />
      <div
        v-else
        class="poster-fallback flex h-full w-full flex-col items-center justify-center gap-2 bg-[#12151C] px-3 text-center text-[#6F7687]"
      >
        <Film class="h-7 w-7 text-[#E5B869]/45" :stroke-width="1.5" />
        <span class="line-clamp-2 text-xs text-[#8C93A4]">{{ displayTitle }}</span>
      </div>

      <!-- Quiet hover play overlay -->
      <div
        data-cinema-dark="true"
        class="absolute inset-0 flex items-center justify-center bg-black/40 opacity-0 transition-opacity duration-150 group-hover:opacity-100"
      >
        <button
          type="button"
          class="flex h-10 w-10 items-center justify-center rounded-full bg-[#E5B869] text-[#0A0C10] shadow-lg transition-transform duration-150 hover:scale-105"
          :title="item.Type === 'BoxSet' ? '查看合集' : '立即播放'"
          @click.stop="emit('quickPlay', item)"
        >
          <Play class="ml-0.5 h-4 w-4 fill-current" />
        </button>
      </div>

      <!-- Top-left razor-sharp video spec micro-badges (max 2) -->
      <div
        v-if="specBadges.length > 0"
        data-cinema-dark="true"
        class="pointer-events-none absolute left-2 top-2 flex items-center gap-1"
      >
        <span
          v-for="badge in specBadges"
          :key="badge"
          class="rounded-[5px] border px-1.5 py-[1px] text-[10px] font-semibold leading-tight tracking-wide backdrop-blur-md"
          :class="
            badge === 'DV'
              ? 'border-[#E5B869]/50 bg-[#0A0C10]/82 text-[#F3D396]'
              : badge === 'HDR'
                ? 'border-[#E5B869]/35 bg-[#0A0C10]/80 text-[#E5B869]'
                : 'border-white/18 bg-[#0A0C10]/80 text-[#EEF0F5]'
          "
        >
          {{ badge }}
        </span>
      </div>

      <!-- Top-right status cluster: subtle favorite heart + watched check / unplayed count -->
      <div
        v-if="isFavorite || item.UserData?.Played || unplayedCount > 0"
        data-cinema-dark="true"
        class="pointer-events-none absolute right-2 top-2 flex items-center gap-1"
      >
        <span
          v-if="isFavorite"
          class="flex h-5 w-5 items-center justify-center rounded-[6px] bg-[#0A0C10]/78 text-[#F28488] backdrop-blur-md"
          title="已收藏"
        >
          <Heart class="h-2.5 w-2.5 fill-current" />
        </span>

        <span
          v-if="item.UserData?.Played"
          class="flex h-5 w-5 items-center justify-center rounded-[6px] bg-[#4CC38A]/90 text-[#0A0C10]"
          title="已看完"
        >
          <Check class="h-3 w-3 stroke-[2.5]" />
        </span>
        <span
          v-else-if="unplayedCount > 0"
          class="flex h-5 min-w-[20px] items-center justify-center rounded-[6px] bg-[#E5B869] px-1.5 text-[10.5px] font-bold text-[#0A0C10] shadow-sm tabular-nums"
          :title="`还有 ${unplayedCount} 集未看`"
        >
          {{ unplayedCount > 99 ? '99+' : unplayedCount }}
        </span>
      </div>

      <!-- Bottom-left rating badge -->
      <div
        v-if="item.CommunityRating"
        data-cinema-dark="true"
        class="pointer-events-none absolute left-2 flex items-center gap-1 rounded-[6px] bg-[#0A0C10]/78 px-1.5 py-0.5 text-[11px] font-medium text-[#F3D396] backdrop-blur-md tabular-nums"
        :class="hasProgressBar ? 'bottom-2.5' : 'bottom-2'"
      >
        <Star class="h-2.5 w-2.5 fill-[#E5B869] text-[#E5B869]" />
        <span>{{ item.CommunityRating.toFixed(1) }}</span>
      </div>

      <!-- Bottom-right remaining minutes on resume cards -->
      <div
        v-if="showRemainingBadge"
        data-cinema-dark="true"
        class="pointer-events-none absolute bottom-2.5 right-2 rounded-[6px] bg-[#0A0C10]/82 px-1.5 py-0.5 text-[10.5px] font-medium text-[#D6DAE4] backdrop-blur-md tabular-nums"
      >
        剩 {{ remainingMinutes }} 分钟
      </div>

      <!-- Resume progress bar -->
      <div
        v-if="hasProgressBar"
        data-cinema-dark="true"
        class="absolute inset-x-0 bottom-0 h-1 bg-black/70"
      >
        <div class="h-full bg-[#E5B869]" :style="{ width: `${progressPct}%` }" />
      </div>
    </div>

    <div class="mt-2 px-0.5">
      <p
        class="truncate text-[13.5px] font-medium leading-snug text-[#EEF0F5] transition-colors group-hover:text-[#F3D396]"
      >
        {{ displayTitle }}
      </p>
      <p v-if="subtitleLine" class="mt-0.5 truncate text-[12px] text-[#7E8597] tabular-nums">
        {{ subtitleLine }}
      </p>
    </div>
  </div>
</template>
