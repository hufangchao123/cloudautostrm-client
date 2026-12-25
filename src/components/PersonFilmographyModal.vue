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
      class="glass-modal-backdrop fixed inset-0 z-[85] flex items-center justify-center p-4 backdrop-blur-lg"
      @click.self="emit('close')"
    >
      <div
        class="modal-surface glass-modal flex max-h-[86dvh] w-full max-w-4xl flex-col overflow-hidden rounded-[28px]"
      >
        <!-- Header -->
        <div
          class="flex items-center justify-between gap-4 border-b border-white/[0.08] px-6 py-4 sm:px-7 sm:py-5"
        >
          <div class="flex min-w-0 items-center gap-3.5">
            <div
              class="glass-avatar-ring flex h-12 w-12 shrink-0 items-center justify-center overflow-hidden rounded-full"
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
                  class="rounded-full bg-[#E5B869]/15 px-2.5 py-0.5 text-[11px] font-medium text-[#E5B869] tabular-nums"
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
            class="glass-close-circle flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
            @click="emit('close')"
          >
            <X class="h-4 w-4" />
          </button>
        </div>

        <!-- Body -->
        <div class="flex-1 space-y-5 overflow-y-auto px-6 py-5 sm:px-7 sm:py-6">
          <!-- Brief Bio when available -->
          <p
            v-if="!loading && personBio"
            class="glass-well line-clamp-3 rounded-[18px] px-4 py-3.5 text-xs leading-relaxed text-[#A0A7B7]"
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
              class="skeleton-block aspect-[2/3] rounded-[16px] border border-white/[0.06] bg-white/[0.05]"
            />
          </div>

          <!-- Error -->
          <div
            v-else-if="errorText"
            class="glass-well flex flex-col items-center justify-center gap-3 rounded-[20px] p-10 text-center"
          >
            <p class="text-sm text-[#F28488]">{{ errorText }}</p>
            <button
              type="button"
              class="glass-pill inline-flex items-center gap-1.5 rounded-full px-5 py-2 text-xs font-medium"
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
          <div v-else class="glass-well rounded-[20px] p-12 text-center">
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

<style scoped>
.glass-modal-backdrop {
  background: rgba(6, 8, 12, 0.64);
}

:global(html.light) .glass-modal-backdrop {
  background: rgba(28, 25, 23, 0.34);
}

.glass-modal {
  background: rgba(16, 20, 30, 0.78);
  backdrop-filter: blur(24px) saturate(155%);
  -webkit-backdrop-filter: blur(24px) saturate(155%);
  border: 1px solid rgba(255, 255, 255, 0.13);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 32px 84px -20px rgba(0, 0, 0, 0.8);
}

:global(html.light) .glass-modal {
  background: rgba(255, 254, 250, 0.82);
  backdrop-filter: blur(24px) saturate(170%);
  -webkit-backdrop-filter: blur(24px) saturate(170%);
  border-color: rgba(255, 255, 255, 0.86);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.98),
    0 28px 72px -18px rgba(28, 25, 23, 0.24),
    0 2px 8px rgba(28, 25, 23, 0.06);
}

.glass-well {
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid rgba(255, 255, 255, 0.09);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.08);
}

:global(html.light) .glass-well {
  background: rgba(255, 255, 255, 0.56);
  border-color: rgba(28, 25, 23, 0.08);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.88);
}

.glass-avatar-ring {
  background: rgba(255, 255, 255, 0.07);
  border: 1px solid rgba(255, 255, 255, 0.14);
}

:global(html.light) .glass-avatar-ring {
  background: rgba(28, 25, 23, 0.05);
  border-color: rgba(28, 25, 23, 0.1);
}

.glass-close-circle,
.glass-pill {
  background: rgba(255, 255, 255, 0.07);
  border: 1px solid rgba(255, 255, 255, 0.12);
  color: #b6bccb;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.14);
  transition:
    background-color 150ms ease,
    border-color 150ms ease,
    color 150ms ease,
    transform 120ms ease;
}

.glass-close-circle:hover,
.glass-pill:hover {
  background: rgba(255, 255, 255, 0.14);
  border-color: rgba(255, 255, 255, 0.22);
  color: #eef0f5;
}

.glass-close-circle:active,
.glass-pill:active {
  transform: scale(0.96);
}

:global(html.light) .glass-close-circle,
:global(html.light) .glass-pill {
  background: rgba(255, 255, 255, 0.72);
  border-color: rgba(28, 25, 23, 0.1);
  color: #44403c;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 2px 8px -3px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-close-circle:hover,
:global(html.light) .glass-pill:hover {
  background: rgba(255, 255, 255, 0.94);
  border-color: rgba(28, 25, 23, 0.18);
  color: #1c1917;
}
</style>
