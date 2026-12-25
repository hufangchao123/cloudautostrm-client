<script setup lang="ts">
import { computed, onBeforeUnmount, reactive, ref, watch } from 'vue';
import { Clock, Search, Trash2, User, X } from 'lucide-vue-next';
import PosterCard from '@/components/PosterCard.vue';
import EpisodeCard from '@/components/EpisodeCard.vue';
import PersonFilmographyModal, {
  type FilmographyPerson,
} from '@/components/PersonFilmographyModal.vue';
import {
  activeProfileId,
  authContext,
  lineRevision,
  openBuiltInPlayer,
  openItemDetail,
  playWithExternalPlayer,
} from '@/stores/appState';
import { buildEmbyHeaders, normalizeBaseUrl } from '@/services/emby';
import { getPersonImageUrl } from '@/services/embyExtras';
import { platformRequest } from '@/services/platform';
import {
  clearSearchHistory,
  recordSearchKeyword,
  removeSearchKeyword,
  searchHistory,
} from '@/composables/useSearchHistory';
import type { EmbyItem } from '@/types/media';

type ResultFilterTab = 'all' | 'movie' | 'series' | 'person';

const query = ref('');
const searching = ref(false);
const mediaResults = ref<EmbyItem[]>([]);
const personResults = ref<FilmographyPerson[]>([]);
const hasSearched = ref(false);
const errorText = ref('');
const activeFilter = ref<ResultFilterTab>('all');
const selectedPerson = ref<FilmographyPerson | null>(null);
const brokenAvatars = reactive<Record<string, boolean>>({});

let debounceTimer: number | null = null;
let historySettleTimer: number | null = null;
let reqSeq = 0;
let skipNextQueryWatch = false;

const quickKeywords = ['科幻', '动作', '悬疑', '纪录片', '动漫', '喜剧'];

const movieItems = computed(() =>
  mediaResults.value.filter((item) => item.Type === 'Movie')
);

const seriesItems = computed(() =>
  mediaResults.value.filter((item) => item.Type === 'Series')
);

const episodeItems = computed(() =>
  mediaResults.value.filter((item) => item.Type === 'Episode')
);

const totalResultCount = computed(
  () =>
    movieItems.value.length +
    seriesItems.value.length +
    episodeItems.value.length +
    personResults.value.length
);

const filterTabs = computed<Array<{ id: ResultFilterTab; label: string; count: number }>>(() => [
  { id: 'all', label: '全部', count: totalResultCount.value },
  { id: 'movie', label: '电影', count: movieItems.value.length },
  { id: 'series', label: '剧集', count: seriesItems.value.length + episodeItems.value.length },
  { id: 'person', label: '演员与主创', count: personResults.value.length },
]);

const showMovies = computed(
  () =>
    (activeFilter.value === 'all' || activeFilter.value === 'movie') &&
    movieItems.value.length > 0
);

const showSeries = computed(
  () =>
    (activeFilter.value === 'all' || activeFilter.value === 'series') &&
    seriesItems.value.length > 0
);

const showEpisodes = computed(
  () =>
    (activeFilter.value === 'all' || activeFilter.value === 'series') &&
    episodeItems.value.length > 0
);

const showPersons = computed(
  () =>
    (activeFilter.value === 'all' || activeFilter.value === 'person') &&
    personResults.value.length > 0
);

const hasVisibleResults = computed(
  () => showMovies.value || showSeries.value || showEpisodes.value || showPersons.value
);

function personAvatarFor(p: FilmographyPerson): string {
  const ctx = authContext.value;
  if (!ctx) return '';
  return getPersonImageUrl(ctx, p, 240);
}

function personKey(p: FilmographyPerson): string {
  return p.Id || p.Name;
}

async function fetchRichMediaSearch(term: string): Promise<EmbyItem[]> {
  const ctx = authContext.value;
  if (!ctx) return [];
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const qs = new URLSearchParams({
    SearchTerm: term,
    Recursive: 'true',
    IncludeItemTypes: 'Movie,Series,Episode',
    Limit: '48',
    Fields:
      'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,SeriesName,ParentIndexNumber,IndexNumber,Genres,MediaSources,UserData',
    ImageTypeLimit: '1',
    EnableImageTypes: 'Primary,Backdrop,Thumb',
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
    throw new Error(res.error || '搜索失败，请稍后重试');
  }
  return Array.isArray(res.data?.Items) ? res.data.Items : [];
}

async function fetchPersonSearch(term: string): Promise<FilmographyPerson[]> {
  const ctx = authContext.value;
  if (!ctx) return [];
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const headers = await buildEmbyHeaders(ctx.accessToken);

  type RawPerson = {
    Id?: string;
    Name?: string;
    Role?: string;
    PrimaryImageTag?: string;
    ImageTags?: Record<string, string>;
  };

  const mapRaw = (items: RawPerson[]): FilmographyPerson[] => {
    const seen = new Set<string>();
    const list: FilmographyPerson[] = [];
    for (const raw of items) {
      const name = String(raw?.Name || '').trim();
      if (!name) continue;
      const dedupeKey = (raw.Id || name).toLowerCase();
      if (seen.has(dedupeKey)) continue;
      seen.add(dedupeKey);
      list.push({
        Id: raw.Id || undefined,
        Name: name,
        Role: raw.Role || undefined,
        PrimaryImageTag: raw.PrimaryImageTag || raw.ImageTags?.Primary || undefined,
      });
    }
    return list;
  };

  // Primary: Emby /Persons endpoint
  const personsQs = new URLSearchParams({
    SearchTerm: term,
    UserId: ctx.userId,
    Limit: '24',
    Fields: 'PrimaryImageAspectRatio',
    ImageTypeLimit: '1',
    EnableImageTypes: 'Primary',
  });
  const primaryRes = await platformRequest<{ Items?: RawPerson[] }>({
    url: `${cleanBase}/Persons?${personsQs.toString()}`,
    method: 'GET',
    headers,
    timeoutMs: 12000,
    responseType: 'json',
  });
  if (primaryRes.ok && Array.isArray(primaryRes.data?.Items) && primaryRes.data.Items.length > 0) {
    return mapRaw(primaryRes.data.Items);
  }

  // Fallback: /Users/{userId}/Items?IncludeItemTypes=Person
  const fallbackQs = new URLSearchParams({
    SearchTerm: term,
    Recursive: 'true',
    IncludeItemTypes: 'Person',
    Limit: '24',
    Fields: 'PrimaryImageAspectRatio',
    ImageTypeLimit: '1',
    EnableImageTypes: 'Primary',
  });
  const fallbackRes = await platformRequest<{ Items?: RawPerson[] }>({
    url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/Items?${fallbackQs.toString()}`,
    method: 'GET',
    headers,
    timeoutMs: 12000,
    responseType: 'json',
  });
  if (fallbackRes.ok && Array.isArray(fallbackRes.data?.Items)) {
    return mapRaw(fallbackRes.data.Items);
  }
  return [];
}

function clearTimers(): void {
  if (debounceTimer !== null) {
    window.clearTimeout(debounceTimer);
    debounceTimer = null;
  }
  if (historySettleTimer !== null) {
    window.clearTimeout(historySettleTimer);
    historySettleTimer = null;
  }
}

async function executeSearch(term: string, opts?: { recordImmediate?: boolean }): Promise<void> {
  const ctx = authContext.value;
  const clean = term.trim();
  if (historySettleTimer !== null) {
    window.clearTimeout(historySettleTimer);
    historySettleTimer = null;
  }

  if (!clean) {
    reqSeq += 1;
    mediaResults.value = [];
    personResults.value = [];
    hasSearched.value = false;
    errorText.value = '';
    searching.value = false;
    activeFilter.value = 'all';
    return;
  }
  if (!ctx) return;

  if (opts?.recordImmediate) {
    recordSearchKeyword(clean);
  }

  const seq = ++reqSeq;
  searching.value = true;
  errorText.value = '';

  try {
    const [mediaRes, personRes] = await Promise.allSettled([
      fetchRichMediaSearch(clean),
      fetchPersonSearch(clean),
    ]);
    if (seq !== reqSeq) return;

    if (mediaRes.status === 'rejected' && personRes.status === 'rejected') {
      throw mediaRes.reason instanceof Error
        ? mediaRes.reason
        : new Error('搜索失败，请稍后重试');
    }

    mediaResults.value = mediaRes.status === 'fulfilled' ? mediaRes.value : [];
    personResults.value = personRes.status === 'fulfilled' ? personRes.value : [];
    hasSearched.value = true;

    const foundAny = mediaResults.value.length > 0 || personResults.value.length > 0;
    if (!opts?.recordImmediate && foundAny) {
      historySettleTimer = window.setTimeout(() => {
        if (query.value.trim() === clean) {
          recordSearchKeyword(clean);
        }
      }, 1400);
    }
  } catch (err) {
    if (seq !== reqSeq) return;
    errorText.value = err instanceof Error ? err.message : '搜索失败，请稍后重试';
  } finally {
    if (seq === reqSeq) {
      searching.value = false;
    }
  }
}

function submitSearchImmediate(term?: string): void {
  const target = term !== undefined ? term : query.value;
  const clean = target.trim();
  if (debounceTimer !== null) {
    window.clearTimeout(debounceTimer);
    debounceTimer = null;
  }
  if (term !== undefined && query.value !== clean) {
    skipNextQueryWatch = true;
    query.value = clean;
  }
  void executeSearch(clean, { recordImmediate: true });
}

function handleSelect(item: EmbyItem): void {
  if (query.value.trim()) {
    recordSearchKeyword(query.value);
  }
  if (item.Type === 'Episode' && item.SeriesId) {
    openItemDetail(item.SeriesId);
    return;
  }
  openItemDetail(item.Id);
}

function handleQuickPlay(item: EmbyItem): void {
  if (query.value.trim()) {
    recordSearchKeyword(query.value);
  }
  if (item.Type === 'Series' || item.Type === 'BoxSet') {
    openItemDetail(item.Id);
    return;
  }
  openBuiltInPlayer(item);
}

function handleOpenPerson(person: FilmographyPerson): void {
  if (query.value.trim()) {
    recordSearchKeyword(query.value);
  }
  selectedPerson.value = person;
}

watch(query, (val) => {
  if (skipNextQueryWatch) {
    skipNextQueryWatch = false;
    return;
  }
  if (debounceTimer !== null) {
    window.clearTimeout(debounceTimer);
    debounceTimer = null;
  }
  if (!val.trim()) {
    void executeSearch('');
    return;
  }
  debounceTimer = window.setTimeout(() => {
    void executeSearch(val);
  }, 320);
});

watch([activeProfileId, lineRevision], () => {
  for (const key of Object.keys(brokenAvatars)) {
    delete brokenAvatars[key];
  }
  if (query.value.trim()) {
    void executeSearch(query.value);
  }
});

onBeforeUnmount(() => {
  clearTimers();
  reqSeq += 1;
});
</script>

<template>
  <div class="safe-pb-page mx-auto max-w-[1440px] space-y-6 px-4 pb-12 pt-2 sm:px-7">
    <div>
      <h1 class="text-2xl font-semibold tracking-tight text-[#EEF0F5]">搜索片库</h1>
      <p class="mt-1 text-xs text-[#7E8597]">
        输入片名、剧名、单集标题或演员导演姓名，实时检索当前影库
      </p>
    </div>

    <!-- Frosted Glass Search Capsule -->
    <form
      class="glass-search-capsule flex max-w-2xl items-center gap-2 rounded-full p-1.5 pl-4"
      @submit.prevent="submitSearchImmediate()"
    >
      <Search class="h-4 w-4 shrink-0 text-[#8C93A4]" />

      <input
        v-model="query"
        type="text"
        placeholder="搜索电影、剧集、单集或演员与主创"
        class="glass-search-input min-w-0 flex-1 bg-transparent py-2 text-sm text-[#EEF0F5] outline-none"
      />

      <button
        v-if="query"
        type="button"
        aria-label="清空搜索词"
        class="flex h-7 w-7 shrink-0 items-center justify-center rounded-full text-[#8C93A4] transition-colors hover:bg-white/10 hover:text-[#EEF0F5]"
        @click="query = ''"
      >
        <X class="h-3.5 w-3.5" />
      </button>

      <button
        type="submit"
        class="gold-btn shrink-0 rounded-full px-5 py-2 text-xs font-semibold sm:px-6"
        :disabled="!query.trim() || searching"
      >
        搜索
      </button>
    </form>

    <!-- Persistent Search History + Quick Keywords when input is empty -->
    <div v-if="!query.trim()" class="space-y-5">
      <!-- Search History -->
      <section v-if="searchHistory.length > 0" class="glass-panel space-y-3 rounded-[22px] p-4 sm:rounded-[26px] sm:p-5">
        <div class="flex items-center justify-between gap-2">
          <div class="flex items-center gap-1.5 text-xs font-medium text-[#8C93A4]">
            <Clock class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>搜索历史</span>
          </div>
          <button
            type="button"
            class="inline-flex items-center gap-1 rounded-full px-2.5 py-1 text-xs text-[#7E8597] transition-colors hover:bg-white/[0.08] hover:text-[#F28488]"
            @click="clearSearchHistory"
          >
            <Trash2 class="h-3 w-3" />
            <span>清空历史</span>
          </button>
        </div>

        <div
          class="no-scrollbar -mx-1 flex flex-nowrap gap-2 overflow-x-auto px-1 pb-0.5 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0"
        >
          <div
            v-for="kw in searchHistory"
            :key="kw"
            class="glass-pill inline-flex shrink-0 items-center overflow-hidden rounded-full text-xs"
          >
            <button
              type="button"
              class="whitespace-nowrap py-1.5 pl-3.5 pr-2 text-left transition-colors hover:text-[#E5B869]"
              @click="submitSearchImmediate(kw)"
            >
              {{ kw }}
            </button>
            <button
              type="button"
              :aria-label="`移除搜索记录 ${kw}`"
              title="移除此记录"
              class="flex h-6 w-6 items-center justify-center rounded-full mr-1 text-[#7E8597] transition-colors hover:bg-white/10 hover:text-[#F28488]"
              @click.stop="removeSearchKeyword(kw)"
            >
              <X class="h-3 w-3" />
            </button>
          </div>
        </div>
      </section>

      <!-- Quick Keywords -->
      <section class="space-y-2.5">
        <p class="text-xs font-medium text-[#7E8597]">常用检索词</p>
        <div
          class="no-scrollbar -mx-4 flex flex-nowrap gap-2 overflow-x-auto px-4 pb-0.5 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0"
        >
          <button
            v-for="kw in quickKeywords"
            :key="kw"
            type="button"
            class="glass-pill shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium"
            @click="submitSearchImmediate(kw)"
          >
            {{ kw }}
          </button>
        </div>
      </section>
    </div>

    <!-- Quick Result Filter Glass Capsules (single-row horizontal scroll on narrow mobile) -->
    <div
      v-if="hasSearched && !searching"
      class="no-scrollbar -mx-4 flex flex-nowrap items-center gap-2 overflow-x-auto px-4 pb-0.5 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0"
    >
      <button
        v-for="tab in filterTabs"
        :key="tab.id"
        type="button"
        class="shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium transition-all duration-150 tabular-nums"
        :class="activeFilter === tab.id ? 'glass-pill-active font-semibold' : 'glass-pill'"
        @click="activeFilter = tab.id"
      >
        {{ tab.label }}（{{ tab.count }}）
      </button>
    </div>

    <!-- Error Notice -->
    <div
      v-if="errorText"
      class="rounded-[18px] border border-[#E5484D]/30 bg-[#E5484D]/10 px-4 py-3 text-xs text-[#FAD4D6] backdrop-blur-[16px]"
    >
      {{ errorText }}
    </div>

    <!-- Loading Skeleton -->
    <div v-if="searching" class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-5">
      <div
        v-for="n in 5"
        :key="n"
        class="skeleton-block aspect-[2/3] rounded-[16px] border border-white/[0.06] bg-white/[0.05]"
      />
    </div>

    <!-- Results -->
    <template v-else-if="hasSearched">
      <!-- Actors & Crew -->
      <section v-if="showPersons" class="space-y-3.5">
        <h2 class="text-[15px] font-semibold text-[#EEF0F5] tabular-nums">
          演员与主创（{{ personResults.length }}）
        </h2>
        <div
          class="grid grid-cols-2 gap-3.5 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-6"
        >
          <button
            v-for="person in personResults"
            :key="personKey(person)"
            type="button"
            class="glass-panel glass-person-card group flex items-center gap-3 rounded-[20px] p-3 text-left transition-all duration-150 hover:-translate-y-0.5"
            @click="handleOpenPerson(person)"
          >
            <div
              class="glass-avatar-ring flex h-12 w-12 shrink-0 items-center justify-center overflow-hidden rounded-full"
            >
              <img
                v-if="personAvatarFor(person) && !brokenAvatars[personKey(person)]"
                :src="personAvatarFor(person)"
                :alt="person.Name"
                loading="lazy"
                class="h-full w-full object-cover"
                @error="brokenAvatars[personKey(person)] = true"
              />
              <User v-else class="h-5 w-5 text-[#E5B869]/80" :stroke-width="1.6" />
            </div>
            <div class="min-w-0 flex-1">
              <p
                class="truncate text-[13.5px] font-medium text-[#EEF0F5] transition-colors group-hover:text-[#F3D396]"
              >
                {{ person.Name }}
              </p>
              <p class="mt-0.5 truncate text-[11.5px] text-[#7E8597]">查看影库作品</p>
            </div>
          </button>
        </div>
      </section>

      <!-- Movies -->
      <section v-if="showMovies" class="space-y-3.5">
        <h2 class="text-[15px] font-semibold text-[#EEF0F5] tabular-nums">
          电影（{{ movieItems.length }}）
        </h2>
        <div
          class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6"
        >
          <PosterCard
            v-for="item in movieItems"
            :key="item.Id"
            :item="item"
            @select="handleSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </section>

      <!-- Series -->
      <section v-if="showSeries" class="space-y-3.5">
        <h2 class="text-[15px] font-semibold text-[#EEF0F5] tabular-nums">
          剧集（{{ seriesItems.length }}）
        </h2>
        <div
          class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6"
        >
          <PosterCard
            v-for="item in seriesItems"
            :key="item.Id"
            :item="item"
            @select="handleSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </section>

      <!-- Episodes -->
      <section v-if="showEpisodes" class="space-y-3.5">
        <h2 class="text-[15px] font-semibold text-[#EEF0F5] tabular-nums">
          相关单集（{{ episodeItems.length }}）
        </h2>
        <div class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
          <EpisodeCard
            v-for="ep in episodeItems"
            :key="ep.Id"
            :episode="ep"
            @play="openBuiltInPlayer"
            @external-play="(e) => playWithExternalPlayer(e)"
          />
        </div>
      </section>

      <!-- Empty State -->
      <div
        v-if="!hasVisibleResults"
        class="glass-panel rounded-[24px] p-10 text-center"
      >
        <p class="text-sm font-semibold text-[#EEF0F5]">
          {{
            totalResultCount > 0
              ? '当前分类下暂无匹配结果'
              : `未找到与“${query}”相关的影片或影人`
          }}
        </p>
        <p class="mt-1.5 text-xs text-[#8C93A4]">
          {{
            totalResultCount > 0
              ? '可切换上方「全部」标签查看其他分类结果'
              : '可尝试缩短片名、输入原名或搜索演员姓名'
          }}
        </p>
        <button
          v-if="totalResultCount > 0 && activeFilter !== 'all'"
          type="button"
          class="glass-pill mt-4 rounded-full px-5 py-2 text-xs font-medium"
          @click="activeFilter = 'all'"
        >
          查看全部结果（{{ totalResultCount }}）
        </button>
      </div>
    </template>

    <!-- Actor / Crew Filmography Modal -->
    <PersonFilmographyModal :person="selectedPerson" @close="selectedPerson = null" />
  </div>
</template>

<style scoped>
.glass-search-capsule {
  background: rgba(18, 22, 32, 0.58);
  backdrop-filter: blur(22px) saturate(150%);
  -webkit-backdrop-filter: blur(22px) saturate(150%);
  border: 1px solid rgba(255, 255, 255, 0.12);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.14),
    0 16px 38px -22px rgba(0, 0, 0, 0.7);
  transition:
    border-color 160ms ease,
    box-shadow 160ms ease,
    background-color 160ms ease;
}

.glass-search-capsule:focus-within {
  border-color: rgba(229, 184, 105, 0.58);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 0 0 3px rgba(229, 184, 105, 0.14),
    0 16px 38px -22px rgba(0, 0, 0, 0.72);
}

.glass-search-input::placeholder {
  color: #7a8296;
}

:global(html.light) .glass-search-capsule {
  background: rgba(255, 254, 251, 0.72);
  backdrop-filter: blur(22px) saturate(170%);
  -webkit-backdrop-filter: blur(22px) saturate(170%);
  border-color: rgba(255, 255, 255, 0.86);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.96),
    0 14px 32px -18px rgba(28, 25, 23, 0.18),
    0 1px 3px rgba(28, 25, 23, 0.06);
}

:global(html.light) .glass-search-capsule:focus-within {
  background: rgba(255, 255, 255, 0.9);
  border-color: rgba(200, 147, 58, 0.7);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.98),
    0 0 0 3px rgba(200, 147, 58, 0.16),
    0 14px 32px -18px rgba(28, 25, 23, 0.18);
}

:global(html.light) .glass-search-input::placeholder {
  color: #9c958d;
}

.glass-panel {
  background: rgba(18, 22, 32, 0.54);
  backdrop-filter: blur(20px) saturate(145%);
  -webkit-backdrop-filter: blur(20px) saturate(145%);
  border: 1px solid rgba(255, 255, 255, 0.1);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.14),
    0 18px 44px -24px rgba(0, 0, 0, 0.68);
}

:global(html.light) .glass-panel {
  background: rgba(255, 254, 251, 0.64);
  backdrop-filter: blur(20px) saturate(165%);
  -webkit-backdrop-filter: blur(20px) saturate(165%);
  border-color: rgba(255, 255, 255, 0.8);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 16px 38px -20px rgba(28, 25, 23, 0.15),
    0 1px 3px rgba(28, 25, 23, 0.05);
}

.glass-person-card:hover {
  border-color: rgba(229, 184, 105, 0.48);
}

:global(html.light) .glass-person-card:hover {
  background: rgba(255, 255, 255, 0.88);
  border-color: rgba(184, 132, 50, 0.52);
}

.glass-avatar-ring {
  background: rgba(255, 255, 255, 0.06);
  border: 1px solid rgba(255, 255, 255, 0.12);
}

:global(html.light) .glass-avatar-ring {
  background: rgba(28, 25, 23, 0.05);
  border-color: rgba(28, 25, 23, 0.1);
}

.glass-pill {
  background: rgba(255, 255, 255, 0.065);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(255, 255, 255, 0.11);
  color: #d6dae4;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.13);
  transition:
    background-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    border-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 120ms cubic-bezier(0.22, 1, 0.36, 1);
}

.glass-pill:hover {
  background: rgba(255, 255, 255, 0.115);
  border-color: rgba(255, 255, 255, 0.2);
  color: #eef0f5;
}

:global(html.light) .glass-pill {
  background: rgba(255, 255, 255, 0.68);
  border-color: rgba(28, 25, 23, 0.1);
  color: #292524;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 3px 10px -4px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-pill:hover {
  background: rgba(255, 255, 255, 0.92);
  border-color: rgba(28, 25, 23, 0.18);
  color: #1c1917;
}

.glass-pill-active {
  background: #e5b869;
  border: 1px solid rgba(255, 240, 200, 0.38);
  color: #0a0c10;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.44),
    0 8px 20px -10px rgba(229, 184, 105, 0.52);
}

:global(html.light) .glass-pill-active {
  background: #1c1917;
  border-color: rgba(28, 25, 23, 0.92);
  color: #faf8f4;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.16),
    0 8px 18px -10px rgba(28, 25, 23, 0.42);
}
</style>
