<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { Film, RefreshCw, User, X } from 'lucide-vue-next';
import PosterCard from '@/components/PosterCard.vue';
import {
  authContext,
  lineRevision,
  openBuiltInPlayer,
  openItemDetail,
} from '@/stores/appState';
import { buildEmbyHeaders, normalizeBaseUrl } from '@/services/emby';
import {
  fetchPersonDetail,
  fetchPersonFilmography,
  getPersonImageUrl,
} from '@/services/embyExtras';
import { platformRequest } from '@/services/platform';
import type { EmbyItem } from '@/types/media';

export interface FilmographyPerson {
  Id?: string;
  Name: string;
  Role?: string;
  PrimaryImageTag?: string;
}

const props = defineProps<{
  person: FilmographyPerson | null;
}>();

const emit = defineEmits<{
  (e: 'close'): void;
}>();

const loading = ref(false);
const errorText = ref('');
const works = ref<EmbyItem[]>([]);
const personBio = ref('');
const avatarBroken = ref(false);

let reqSeq = 0;

const avatarUrl = computed(() => {
  const p = props.person;
  const ctx = authContext.value;
  if (!p || !ctx) return '';
  return getPersonImageUrl(ctx, p, 240);
});

async function queryFilmographyByName(personName: string): Promise<EmbyItem[]> {
  const ctx = authContext.value;
  const cleanName = personName.trim();
  if (!ctx || !cleanName) return [];
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const qs = new URLSearchParams({
    Person: cleanName,
    Recursive: 'true',
    IncludeItemTypes: 'Movie,Series',
    SortBy: 'PremiereDate,ProductionYear,CommunityRating,SortName',
    SortOrder: 'Descending',
    Limit: '48',
    Fields:
      'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres,MediaSources,UserData',
    ImageTypeLimit: '1',
    EnableImageTypes: 'Primary,Backdrop',
  });
  const headers = await buildEmbyHeaders(ctx.accessToken);
  const res = await platformRequest<{ Items?: EmbyItem[] }>({
    url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/Items?${qs.toString()}`,
    method: 'GET',
    headers,
    timeoutMs: 15000,
    responseType: 'json',
  });
  if (!res.ok) {
    if (res.status === 401) {
      throw new Error('登录状态已失效，请重新登录');
    }
    throw new Error(res.error || '加载演员作品列表失败');
  }
  return res.data?.Items || [];
}

async function loadFilmography(): Promise<void> {
  const p = props.person;
  const ctx = authContext.value;
  if (!p || !ctx) {
    reqSeq += 1;
    works.value = [];
    personBio.value = '';
    errorText.value = '';
    loading.value = false;
    return;
  }

  const seq = ++reqSeq;
  loading.value = true;
  errorText.value = '';
  personBio.value = '';
  avatarBroken.value = false;

  try {
    const [detailRes, byIdItems] = await Promise.all([
      p.Id ? fetchPersonDetail(ctx, p.Id) : Promise.resolve(null),
      p.Id ? fetchPersonFilmography(ctx, p.Id, 48) : Promise.resolve([]),
    ]);
    if (seq !== reqSeq) return;

    if (detailRes?.Overview) {
      personBio.value = detailRes.Overview.trim();
    }

    let list = byIdItems;
    if (list.length === 0 && p.Name.trim()) {
      list = await queryFilmographyByName(p.Name);
    }
    if (seq !== reqSeq) return;
    works.value = list;
  } catch (err) {
    if (seq !== reqSeq) return;
    works.value = [];
    errorText.value = err instanceof Error ? err.message : '加载影人作品失败，请稍后重试';
  } finally {
    if (seq === reqSeq) {
      loading.value = false;
    }
  }
}

function handleSelectItem(item: EmbyItem): void {
  emit('close');
  openItemDetail(item.Id);
}

function handleQuickPlay(item: EmbyItem): void {
  emit('close');
  if (item.Type === 'Series' || item.Type === 'BoxSet') {
    openItemDetail(item.Id);
    return;
  }
  openBuiltInPlayer(item);
}

function handleKeyDown(evt: KeyboardEvent): void {
  if (evt.key === 'Escape' && props.person) {
    evt.preventDefault();
    emit('close');
  }
}

watch(
  () => props.person,
  (next) => {
    if (next) {
      window.addEventListener('keydown', handleKeyDown);
      void loadFilmography();
    } else {
      window.removeEventListener('keydown', handleKeyDown);
      reqSeq += 1;
    }
  },
  { immediate: true }
);

watch(lineRevision, () => {
  if (props.person) {
    void loadFilmography();
  }
});

onBeforeUnmount(() => {
  window.removeEventListener('keydown', handleKeyDown);
  reqSeq += 1;
});
</script>

<template>
  <Teleport to="body">
    <div
      v-if="person"
      role="dialog"
      aria-modal="true"
      data-tv-trap
      class="fixed inset-0 z-[85] flex items-center justify-center bg-black/72 p-4 backdrop-blur-md"
      @click.self="emit('close')"
    >
      <div
        class="modal-surface flex max-h-[86dvh] w-full max-w-4xl flex-col overflow-hidden rounded-[24px] shadow-cinema sm:rounded-[28px]"
      >
        <!-- Header -->
        <div
          class="flex items-center justify-between gap-4 border-b border-white/[0.06] px-6 py-4"
        >
          <div class="flex min-w-0 items-center gap-3.5">
            <div
              class="flex h-12 w-12 shrink-0 items-center justify-center overflow-hidden rounded-full border border-white/[0.1] bg-[#171B24]"
            >
              <img
                v-if="avatarUrl && !avatarBroken"
                :src="avatarUrl"
                :alt="person.Name"
                class="h-full w-full object-cover"
                @error="avatarBroken = true"
              />
              <User v-else class="h-5 w-5 text-[#E5B869]" :stroke-width="1.75" />
            </div>

            <div class="min-w-0">
              <div class="flex flex-wrap items-center gap-2">
                <h3 class="truncate text-[16px] font-semibold text-[#EEF0F5]">
                  {{ person.Name }}
                </h3>
                <span
                  v-if="!loading && !errorText"
                  class="rounded-[6px] bg-[#E5B869]/15 px-2 py-0.5 text-[11px] font-medium text-[#E5B869] tabular-nums"
                >
                  影库收录 {{ works.length }} 部
                </span>
              </div>
              <p class="mt-0.5 truncate text-xs text-[#8C93A4]">
                {{
                  person.Role
                    ? `参演角色：${person.Role} · 影库相关作品`
                    : '当前影库参演及执导作品'
                }}
              </p>
            </div>
          </div>

          <button
            type="button"
            data-tv-close
            aria-label="关闭"
            title="关闭"
            class="shrink-0 rounded-[10px] p-2 text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
            @click="emit('close')"
          >
            <X class="h-4 w-4" />
          </button>
        </div>

        <!-- Body -->
        <div class="flex-1 space-y-5 overflow-y-auto px-6 py-5">
          <!-- Brief Bio when available -->
          <p
            v-if="!loading && personBio"
            class="line-clamp-3 rounded-[12px] border border-white/[0.06] bg-[#12151C] px-4 py-3 text-xs leading-relaxed text-[#A0A7B7]"
          >
            {{ personBio }}
          </p>

          <!-- Loading Skeleton -->
          <div
            v-if="loading"
            class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5"
          >
            <div
              v-for="n in 10"
              :key="n"
              class="skeleton-block aspect-[2/3] rounded-[12px] bg-[#12151C]"
            />
          </div>

          <!-- Error -->
          <div
            v-else-if="errorText"
            class="cinema-row flex flex-col items-center justify-center gap-3 rounded-[14px] p-10 text-center"
          >
            <p class="text-sm text-[#F28488]">{{ errorText }}</p>
            <button
              type="button"
              class="ghost-btn inline-flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-xs"
              @click="loadFilmography"
            >
              <RefreshCw class="h-3.5 w-3.5" />
              <span>重试加载</span>
            </button>
          </div>

          <!-- Filmography Poster Grid -->
          <div
            v-else-if="works.length > 0"
            class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5"
          >
            <PosterCard
              v-for="work in works"
              :key="work.Id"
              :item="work"
              @select="handleSelectItem"
              @quick-play="handleQuickPlay"
            />
          </div>

          <!-- Empty State -->
          <div v-else class="cinema-row rounded-[14px] p-12 text-center">
            <Film class="mx-auto h-9 w-9 text-[#6F7687]" :stroke-width="1.5" />
            <p class="mt-3 text-sm font-medium text-[#EEF0F5]">
              当前影库暂未收录「{{ person.Name }}」的影片
            </p>
            <p class="mt-1 text-xs text-[#8C93A4]">可以切换其他影库线路或稍后再来查看</p>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>
