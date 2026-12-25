<script setup lang="ts">
import { computed, ref } from 'vue';
import { Check, Film, Play, Star } from 'lucide-vue-next';
import { authContext } from '@/stores/appState';
import { formatProgressPercent, getItemBackdropUrl, getItemPosterUrl } from '@/services/emby';
import type { EmbyItem } from '@/types/media';

const props = withDefaults(
  defineProps<{
    item: EmbyItem;
    landscape?: boolean;
  }>(),
  {
    landscape: false,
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

const progressPct = computed(() => formatProgressPercent(props.item));

const subtitleLine = computed(() => {
  if (props.item.Type === 'Episode' && props.item.SeriesName) {
    const s = props.item.ParentIndexNumber !== undefined ? `第${props.item.ParentIndexNumber}季` : '';
    const e = props.item.IndexNumber !== undefined ? `第${props.item.IndexNumber}集` : '';
    return `${props.item.SeriesName} ${s}${e}`.trim();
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
    class="group relative flex cursor-pointer flex-col text-left transition-transform duration-150 ease-[cubic-bezier(0.22,1,0.36,1)] hover:-translate-y-0.5"
    @click="emit('select', item)"
  >
    <div
      class="relative overflow-hidden rounded-[12px] border border-white/[0.07] bg-[#12151C] transition-colors duration-150 group-hover:border-[#E5B869]/45"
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
        class="flex h-full w-full flex-col items-center justify-center gap-2 bg-[#12151C] px-3 text-center text-[#6F7687]"
      >
        <Film class="h-7 w-7 text-[#E5B869]/45" :stroke-width="1.5" />
        <span class="line-clamp-2 text-xs text-[#8C93A4]">{{ displayTitle }}</span>
      </div>

      <!-- Quiet hover play overlay -->
      <div
        class="absolute inset-0 flex items-center justify-center bg-black/40 opacity-0 transition-opacity duration-150 group-hover:opacity-100"
      >
        <button
          type="button"
          class="flex h-10 w-10 items-center justify-center rounded-full bg-[#E5B869] text-[#0A0C10] shadow-lg transition-transform duration-150 hover:scale-105"
          title="立即播放"
          @click.stop="emit('quickPlay', item)"
        >
          <Play class="ml-0.5 h-4 w-4 fill-current" />
        </button>
      </div>

      <!-- Rating badge -->
      <div
        v-if="item.CommunityRating"
        class="absolute left-2 top-2 flex items-center gap-1 rounded-[6px] bg-[#0A0C10]/78 px-1.5 py-0.5 text-[11px] font-medium text-[#F3D396] backdrop-blur-md tabular-nums"
      >
        <Star class="h-2.5 w-2.5 fill-[#E5B869] text-[#E5B869]" />
        <span>{{ item.CommunityRating.toFixed(1) }}</span>
      </div>

      <!-- Watched badge -->
      <div
        v-if="item.UserData?.Played"
        class="absolute right-2 top-2 flex h-5 w-5 items-center justify-center rounded-[6px] bg-[#4CC38A]/90 text-[#0A0C10]"
        title="已看完"
      >
        <Check class="h-3 w-3 stroke-[2.5]" />
      </div>

      <!-- Resume progress bar -->
      <div v-if="progressPct > 0 && progressPct < 98" class="absolute inset-x-0 bottom-0 h-1 bg-black/70">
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
