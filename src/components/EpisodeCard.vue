<script setup lang="ts">
import { computed, ref } from 'vue';
import { Check, ExternalLink, Film, Play } from 'lucide-vue-next';
import { authContext } from '@/stores/appState';
import { formatProgressPercent, formatRuntimeTicks, getItemBackdropUrl } from '@/services/emby';
import type { EmbyItem } from '@/types/media';

const props = defineProps<{
  episode: EmbyItem;
}>();

const emit = defineEmits<{
  (e: 'play', episode: EmbyItem): void;
  (e: 'externalPlay', episode: EmbyItem): void;
}>();

const imgBroken = ref(false);

const thumbUrl = computed(() => {
  const ctx = authContext.value;
  if (!ctx) return '';
  return getItemBackdropUrl(ctx, props.episode, 560);
});

const progressPct = computed(() => formatProgressPercent(props.episode));
const durationText = computed(() => formatRuntimeTicks(props.episode.RunTimeTicks));
</script>

<template>
  <div
    class="group flex flex-col overflow-hidden rounded-[14px] border border-white/[0.06] bg-[#12151C] shadow-[inset_0_1px_0_rgba(255,255,255,0.04)] transition-colors duration-150 hover:border-white/[0.14]"
  >
    <div
      class="relative aspect-video cursor-pointer overflow-hidden bg-[#0D0F14]"
      @click="emit('play', episode)"
    >
      <img
        v-if="thumbUrl && !imgBroken"
        :src="thumbUrl"
        :alt="episode.Name"
        loading="lazy"
        class="h-full w-full object-cover transition-[filter] duration-150 group-hover:brightness-105"
        @error="imgBroken = true"
      />
      <div v-else class="poster-fallback flex h-full w-full items-center justify-center text-[#6F7687]">
        <Film class="h-7 w-7 text-[#E5B869]/40" :stroke-width="1.5" />
      </div>

      <div
        data-cinema-dark="true"
        class="absolute inset-0 flex items-center justify-center bg-black/40 opacity-0 transition-opacity duration-150 group-hover:opacity-100"
      >
        <div
          class="flex h-10 w-10 items-center justify-center rounded-full bg-[#E5B869] text-[#0A0C10] shadow-lg"
        >
          <Play class="ml-0.5 h-4 w-4 fill-current" />
        </div>
      </div>

      <div
        v-if="episode.IndexNumber !== undefined"
        data-cinema-dark="true"
        class="absolute left-2 top-2 rounded-[6px] bg-[#0A0C10]/80 px-2 py-0.5 text-[11px] font-medium text-[#EEF0F5] backdrop-blur-md tabular-nums"
      >
        第 {{ episode.IndexNumber }} 集
      </div>

      <div
        v-if="episode.UserData?.Played"
        data-cinema-dark="true"
        class="absolute right-2 top-2 flex h-5 w-5 items-center justify-center rounded-[6px] bg-[#4CC38A]/90 text-[#0A0C10]"
        title="已看完"
      >
        <Check class="h-3 w-3 stroke-[2.5]" />
      </div>

      <div
        v-if="progressPct > 0 && progressPct < 98"
        data-cinema-dark="true"
        class="absolute inset-x-0 bottom-0 h-1 bg-black/70"
      >
        <div class="h-full bg-[#E5B869]" :style="{ width: `${progressPct}%` }" />
      </div>
    </div>

    <div class="flex flex-1 flex-col justify-between p-4">
      <div>
        <div class="flex items-start justify-between gap-2">
          <h4 class="line-clamp-1 text-[13.5px] font-medium text-[#EEF0F5]">
            {{ episode.Name || `第 ${episode.IndexNumber ?? ''} 集` }}
          </h4>
          <span v-if="durationText" class="shrink-0 text-[12px] text-[#7E8597] tabular-nums">
            {{ durationText }}
          </span>
        </div>
        <p v-if="episode.Overview" class="mt-1.5 line-clamp-2 text-[12px] leading-relaxed text-[#8C93A4]">
          {{ episode.Overview }}
        </p>
      </div>

      <div class="mt-3.5 flex items-center gap-2">
        <button
          type="button"
          class="gold-btn flex flex-1 items-center justify-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs"
          @click="emit('play', episode)"
        >
          <Play class="h-3.5 w-3.5 fill-current" />
          <span>{{ progressPct > 2 && progressPct < 95 ? `继续播放 (${progressPct}%)` : '立即播放' }}</span>
        </button>
        <button
          type="button"
          class="ghost-btn flex items-center justify-center gap-1 rounded-[9px] px-2.5 py-1.5 text-xs"
          title="用本机播放器打开"
          @click="emit('externalPlay', episode)"
        >
          <ExternalLink class="h-3.5 w-3.5" />
          <span>外调</span>
        </button>
      </div>
    </div>
  </div>
</template>
