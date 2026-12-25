<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import {
  AlertCircle,
  Check,
  Download,
  Info,
  Loader2,
  RefreshCw,
  Search,
  Sparkles,
  Subtitles,
  X,
} from 'lucide-vue-next';
import { authContext, pushToast } from '@/stores/appState';
import { buildEmbyHeaders, normalizeBaseUrl } from '@/services/emby';
import { platformRequest } from '@/services/platform';

interface EmbyRemoteSubtitleItem {
  Id?: string;
  Name?: string;
  ProviderName?: string;
  Format?: string;
  Author?: string;
  Comment?: string;
  DateCreated?: string;
  CommunityRating?: number;
  DownloadCount?: number;
  IsHashMatch?: boolean;
  IsForced?: boolean;
  IsHearingImpaired?: boolean;
  ThreeLetterISOLanguageName?: string;
  Language?: string;
}

interface NormalizedSubtitleResult {
  id: string;
  name: string;
  format: string;
  providerName: string;
  isHashMatch: boolean;
  isBilingual: boolean;
  downloadCount: number;
  author: string;
  comment: string;
}

interface LanguageOption {
  id: 'chi' | 'zht' | 'bilingual' | 'eng' | 'jpn';
  label: string;
  embyLang: string;
  preferBilingual: boolean;
}

const LANGUAGE_OPTIONS: LanguageOption[] = [
  { id: 'chi', label: '简体中文', embyLang: 'chi', preferBilingual: false },
  { id: 'zht', label: '繁体中文', embyLang: 'zht', preferBilingual: false },
  { id: 'bilingual', label: '中英双语', embyLang: 'chi', preferBilingual: true },
  { id: 'eng', label: '英语', embyLang: 'eng', preferBilingual: false },
  { id: 'jpn', label: '日语', embyLang: 'jpn', preferBilingual: false },
];

const props = defineProps<{
  open: boolean;
  itemId: string;
  itemTitle: string;
}>();

const emit = defineEmits<{
  (e: 'close'): void;
  (e: 'downloaded'): void;
}>();

const selectedLangId = ref<LanguageOption['id']>('chi');
const keywordFilter = ref<string>('');
const searching = ref<boolean>(false);
const hasSearched = ref<boolean>(false);
const searchError = ref<string>('');
const noPluginHint = ref<boolean>(false);
const results = ref<NormalizedSubtitleResult[]>([]);
const downloadingId = ref<string>('');
const downloadedMap = ref<Record<string, boolean>>({});

let searchSeq = 0;

const activeLanguage = computed<LanguageOption>(
  () => LANGUAGE_OPTIONS.find((opt) => opt.id === selectedLangId.value) || LANGUAGE_OPTIONS[0]
);

function detectBilingual(raw: EmbyRemoteSubtitleItem): boolean {
  const haystack = `${raw.Name || ''} ${raw.Comment || ''}`;
  return /双语|中英|英中|简英|繁英|bilingual|chs[&._\-\s+]*eng|eng[&._\-\s+]*chs|cht[&._\-\s+]*eng|zh[&._\-\s+]*en/i.test(
    haystack
  );
}

function normalizeFormat(rawFormat?: string, rawName?: string): string {
  const direct = String(rawFormat || '')
    .trim()
    .replace(/^\./, '')
    .toLowerCase();
  if (direct) return `.${direct}`;
  const match = String(rawName || '').match(/\.(srt|ass|ssa|vtt|sub|sup)$/i);
  return match ? `.${match[1].toLowerCase()}` : '.srt';
}

function normalizeSubtitleItem(raw: EmbyRemoteSubtitleItem): NormalizedSubtitleResult | null {
  const id = String(raw.Id || '').trim();
  if (!id) return null;
  const name = String(raw.Name || '').trim() || '未命名在线字幕';
  return {
    id,
    name,
    format: normalizeFormat(raw.Format, name),
    providerName: String(raw.ProviderName || '').trim() || '在线字幕源',
    isHashMatch: Boolean(raw.IsHashMatch),
    isBilingual: detectBilingual(raw),
    downloadCount: typeof raw.DownloadCount === 'number' && raw.DownloadCount > 0 ? raw.DownloadCount : 0,
    author: String(raw.Author || '').trim(),
    comment: String(raw.Comment || '').trim(),
  };
}

const filteredResults = computed<NormalizedSubtitleResult[]>(() => {
  const kw = keywordFilter.value.trim().toLowerCase();
  const base = kw
    ? results.value.filter(
        (sub) =>
          sub.name.toLowerCase().includes(kw) ||
          sub.providerName.toLowerCase().includes(kw) ||
          sub.format.toLowerCase().includes(kw) ||
          sub.comment.toLowerCase().includes(kw)
      )
    : results.value;

  const preferBi = activeLanguage.value.preferBilingual;
  return [...base].sort((a, b) => {
    if (preferBi && a.isBilingual !== b.isBilingual) {
      return a.isBilingual ? -1 : 1;
    }
    if (a.isHashMatch !== b.isHashMatch) {
      return a.isHashMatch ? -1 : 1;
    }
    return b.downloadCount - a.downloadCount;
  });
});

const bilingualMatchedCount = computed<number>(
  () => results.value.filter((item) => item.isBilingual).length
);

function formatDownloadCount(count: number): string {
  if (count >= 10000) {
    return `${(count / 10000).toFixed(1)} 万次下载`;
  }
  return `${count.toLocaleString('zh-CN')} 次下载`;
}

async function searchRemoteSubtitles(): Promise<void> {
  const ctx = authContext.value;
  const targetId = props.itemId.trim();
  if (!props.open || !ctx || !targetId) return;

  const seq = ++searchSeq;
  searching.value = true;
  hasSearched.value = false;
  searchError.value = '';
  noPluginHint.value = false;
  results.value = [];

  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const langCode = activeLanguage.value.embyLang;
    const url = `${cleanBase}/Items/${encodeURIComponent(targetId)}/RemoteSearch/Subtitles/${encodeURIComponent(langCode)}`;

    const res = await platformRequest<EmbyRemoteSubtitleItem[]>({
      url,
      method: 'GET',
      headers,
      timeoutMs: 18000,
      responseType: 'json',
    });

    if (seq !== searchSeq) return;

    if (!res.ok) {
      if (res.status === 404 || res.status === 405 || res.status === 501) {
        noPluginHint.value = true;
        results.value = [];
        return;
      }
      if (res.status === 401 || res.status === 403) {
        searchError.value = '当前影库账号暂无在线搜字幕权限，请确认已登录并由管理员开启字幕权限';
        return;
      }
      searchError.value = res.error || '查询在线字幕失败，请检查当前线路或稍后重试';
      return;
    }

    const list = Array.isArray(res.data) ? res.data : [];
    const normalized = list
      .map(normalizeSubtitleItem)
      .filter((entry): entry is NormalizedSubtitleResult => entry !== null);

    results.value = normalized;
    if (normalized.length === 0) {
      noPluginHint.value = true;
    }
  } catch (err) {
    if (seq !== searchSeq) return;
    searchError.value = err instanceof Error ? err.message : '搜索在线字幕时出现异常，请稍后再试';
  } finally {
    if (seq === searchSeq) {
      searching.value = false;
      hasSearched.value = true;
    }
  }
}

function handleSelectLanguage(langId: LanguageOption['id']): void {
  if (selectedLangId.value === langId && hasSearched.value && !searchError.value) return;
  selectedLangId.value = langId;
  void searchRemoteSubtitles();
}

async function handleDownloadSubtitle(sub: NormalizedSubtitleResult): Promise<void> {
  const ctx = authContext.value;
  const targetId = props.itemId.trim();
  if (!ctx || !targetId || downloadingId.value) return;

  downloadingId.value = sub.id;
  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const url = `${cleanBase}/Items/${encodeURIComponent(targetId)}/RemoteSearch/Subtitles/${encodeURIComponent(sub.id)}`;

    const res = await platformRequest<string>({
      url,
      method: 'POST',
      headers,
      timeoutMs: 20000,
      responseType: 'text',
    });

    if (!res.ok) {
      if (res.status === 401 || res.status === 403) {
        pushToast('error', '当前账号没有下载字幕的权限，请联系影库管理员开启');
      } else if (res.status === 404) {
        pushToast('error', '该条字幕已失效或服务端暂不支持直接下载，请换一条试试');
      } else {
        pushToast('error', res.error || '字幕下载失败，请换一条字幕或稍后再试');
      }
      return;
    }

    downloadedMap.value = {
      ...downloadedMap.value,
      [sub.id]: true,
    };
    pushToast('success', '字幕已下载并挂载到影库，在播放器字幕列表中即可选用');
    emit('downloaded');
  } catch (err) {
    pushToast('error', err instanceof Error ? err.message : '下载字幕时出现网络错误');
  } finally {
    downloadingId.value = '';
  }
}

function handleClose(): void {
  emit('close');
}

function handleKeyDown(evt: KeyboardEvent): void {
  if (!props.open) return;
  if (evt.key === 'Escape') {
    evt.preventDefault();
    evt.stopPropagation();
    handleClose();
  }
}

watch(
  [() => props.open, () => props.itemId],
  ([isOpen, nextId], [, prevId]) => {
    if (nextId !== prevId) {
      downloadedMap.value = {};
      keywordFilter.value = '';
      results.value = [];
      searchError.value = '';
      noPluginHint.value = false;
    }
    if (isOpen && nextId) {
      keywordFilter.value = '';
      void searchRemoteSubtitles();
    } else if (!isOpen) {
      searchSeq += 1;
      searching.value = false;
    }
  },
  { immediate: true }
);

onMounted(() => {
  window.addEventListener('keydown', handleKeyDown, true);
});

onBeforeUnmount(() => {
  searchSeq += 1;
  window.removeEventListener('keydown', handleKeyDown, true);
});
</script>

<template>
  <Teleport to="body">
    <div
      v-if="open"
      class="fixed inset-0 z-[94] flex items-center justify-center bg-black/72 p-4 backdrop-blur-md"
      @click.self="handleClose"
    >
      <div
        class="modal-surface flex max-h-[86dvh] w-full max-w-2xl flex-col overflow-hidden rounded-[24px] shadow-cinema sm:rounded-[28px]"
        @keydown.stop
      >
        <!-- Header -->
        <div class="flex items-start justify-between gap-3 border-b border-white/[0.06] px-6 py-4">
          <div class="min-w-0">
            <h3 class="flex items-center gap-2 text-[15px] font-semibold text-[#EEF0F5]">
              <Subtitles class="h-4 w-4 shrink-0 text-[#E5B869]" />
              <span>在线搜索字幕</span>
            </h3>
            <p class="mt-0.5 truncate text-xs text-[#8C93A4]">
              {{ itemTitle || '当前影片' }} · 下载后将自动保存到影库并供所有设备共用
            </p>
          </div>
          <button
            type="button"
            class="shrink-0 rounded-[9px] p-1.5 text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
            aria-label="关闭窗口"
            @click="handleClose"
          >
            <X class="h-4 w-4" />
          </button>
        </div>

        <!-- Language Selector & Toolbar -->
        <div class="space-y-3 border-b border-white/[0.06] px-6 py-3.5">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <div class="flex flex-wrap items-center gap-1.5">
              <button
                v-for="lang in LANGUAGE_OPTIONS"
                :key="lang.id"
                type="button"
                class="rounded-[9px] px-3 py-1.5 text-xs font-medium transition-colors"
                :class="
                  selectedLangId === lang.id
                    ? 'bg-[#E5B869] text-[#0A0C10]'
                    : 'border border-white/[0.07] bg-[#12151C] text-[#A0A7B7] hover:border-white/[0.14] hover:text-[#EEF0F5]'
                "
                @click="handleSelectLanguage(lang.id)"
              >
                {{ lang.label }}
              </button>
            </div>

            <button
              type="button"
              class="ghost-btn flex items-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs"
              :disabled="searching"
              @click="searchRemoteSubtitles"
            >
              <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin text-[#E5B869]': searching }" />
              <span>{{ searching ? '搜索中' : '重新搜索' }}</span>
            </button>
          </div>

          <!-- Local filter bar when there are results -->
          <div v-if="results.length > 0" class="relative">
            <Search class="pointer-events-none absolute left-3 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-[#6F7687]" />
            <input
              v-model="keywordFilter"
              type="text"
              placeholder="按字幕名称、来源或格式快速筛选（例如：双语、特效、ass）"
              class="cinema-input w-full rounded-[10px] py-2 pl-9 pr-3 text-xs"
            />
          </div>

          <p
            v-if="activeLanguage.preferBilingual && results.length > 0 && bilingualMatchedCount === 0"
            class="flex items-center gap-1.5 text-[11px] text-[#8C93A4]"
          >
            <Info class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
            <span>未识别到文件名明确标注“双语”的条目，已为您保留中文候选字幕供挑选</span>
          </p>
        </div>

        <!-- Body -->
        <div class="flex-1 overflow-y-auto px-6 py-4">
          <!-- Loading Skeletons -->
          <div v-if="searching" class="space-y-3">
            <div class="flex items-center gap-2 text-xs text-[#8C93A4]">
              <Loader2 class="h-3.5 w-3.5 animate-spin text-[#E5B869]" />
              <span>正在向影库字幕插件查询「{{ activeLanguage.label }}」可用字幕...</span>
            </div>
            <div
              v-for="n in 4"
              :key="n"
              class="skeleton-block h-[76px] rounded-[14px] bg-[#12151C]"
            />
          </div>

          <!-- Network / Permission Error -->
          <div
            v-else-if="searchError"
            class="rounded-[14px] border border-[#E5484D]/25 bg-[#12151C] p-6 text-center"
          >
            <AlertCircle class="mx-auto h-8 w-8 text-[#F28488]" :stroke-width="1.6" />
            <p class="mt-2.5 text-sm font-medium text-[#EEF0F5]">暂时无法获取在线字幕</p>
            <p class="mt-1 text-xs leading-relaxed text-[#8C93A4]">{{ searchError }}</p>
            <button
              type="button"
              class="gold-btn mt-4 inline-flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-xs"
              @click="searchRemoteSubtitles"
            >
              <RefreshCw class="h-3.5 w-3.5" />
              <span>重试搜索</span>
            </button>
          </div>

          <!-- Empty / No Remote Subtitle Plugin Configured -->
          <div
            v-else-if="noPluginHint || (hasSearched && results.length === 0)"
            class="space-y-4 rounded-[16px] border border-white/[0.06] bg-[#12151C] p-5"
          >
            <div class="flex items-start gap-3">
              <div
                class="flex h-10 w-10 shrink-0 items-center justify-center rounded-[12px] bg-[#E5B869]/15 text-[#E5B869]"
              >
                <Subtitles class="h-5 w-5" />
              </div>
              <div class="min-w-0">
                <h4 class="text-sm font-semibold text-[#EEF0F5]">
                  暂未找到「{{ activeLanguage.label }}」在线字幕
                </h4>
                <p class="mt-1 text-xs leading-relaxed text-[#8C93A4]">
                  这通常是因为影库服务端尚未安装在线字幕插件，或当前片源暂未收录该语种字幕。您可以通过以下两种方式快速解决：
                </p>
              </div>
            </div>

            <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
              <div class="rounded-[12px] border border-white/[0.06] bg-[#0F1218] p-3.5">
                <p class="text-xs font-semibold text-[#EEF0F5]">方式一：在 Emby 后台启用字幕插件</p>
                <p class="mt-1.5 text-[11.5px] leading-relaxed text-[#8C93A4]">
                  打开 Emby 控制台 → 插件目录，搜索安装并启用 <span class="text-[#EEF0F5]">OpenSubtitles</span> 或
                  <span class="text-[#EEF0F5]">SubHD</span> 等字幕插件；配置好账号后回到此处点击“重新搜索”，即可一键下载并挂载字幕。
                </p>
              </div>

              <div class="rounded-[12px] border border-white/[0.06] bg-[#0F1218] p-3.5">
                <p class="text-xs font-semibold text-[#EEF0F5]">方式二：直接在播放器挂载本地字幕</p>
                <p class="mt-1.5 text-[11.5px] leading-relaxed text-[#8C93A4]">
                  如果设备里已下载好 <span class="text-[#EEF0F5]">.srt</span> 或
                  <span class="text-[#EEF0F5]">.ass</span> 字幕文件，进入播放画面后点击底部的「字幕」按钮，即可直接选择本地字幕文件加载观看。
                </p>
              </div>
            </div>
          </div>

          <!-- Filter yielded 0 items -->
          <div
            v-else-if="filteredResults.length === 0"
            class="rounded-[14px] border border-white/[0.06] bg-[#12151C] p-6 text-center"
          >
            <p class="text-sm font-medium text-[#EEF0F5]">没有匹配“{{ keywordFilter }}”的字幕</p>
            <button
              type="button"
              class="ghost-btn mt-3 rounded-[9px] px-3.5 py-1.5 text-xs"
              @click="keywordFilter = ''"
            >
              清空筛选条件
            </button>
          </div>

          <!-- Subtitle Results List -->
          <div v-else class="space-y-2.5">
            <div class="flex items-center justify-between text-xs text-[#7E8597] tabular-nums">
              <span>共找到 {{ filteredResults.length }} 条候选字幕（精准匹配已优先置顶）</span>
            </div>

            <div
              v-for="sub in filteredResults"
              :key="sub.id"
              class="flex flex-col gap-3 rounded-[14px] border p-4 transition-colors sm:flex-row sm:items-center sm:justify-between"
              :class="
                downloadedMap[sub.id]
                  ? 'border-[#4CC38A]/35 bg-[#12151C]'
                  : sub.isHashMatch
                    ? 'border-[#E5B869]/30 bg-[#181C26]'
                    : 'border-white/[0.06] bg-[#12151C] hover:border-white/[0.14]'
              "
            >
              <div class="min-w-0 flex-1 space-y-1.5">
                <p class="break-words text-[13.5px] font-medium leading-snug text-[#EEF0F5]">
                  {{ sub.name }}
                </p>

                <div class="flex flex-wrap items-center gap-1.5 text-[11px]">
                  <span
                    class="rounded-[6px] px-2 py-0.5 font-semibold uppercase"
                    :class="
                      sub.format === '.ass' || sub.format === '.ssa'
                        ? 'bg-[#E5B869]/15 text-[#E5B869]'
                        : 'bg-white/[0.06] text-[#D6DAE4]'
                    "
                  >
                    {{ sub.format }}
                  </span>

                  <span
                    v-if="sub.isHashMatch"
                    class="inline-flex items-center gap-1 rounded-[6px] bg-[#4CC38A]/12 px-2 py-0.5 font-medium text-[#4CC38A]"
                  >
                    <Sparkles class="h-3 w-3" />
                    精准匹配
                  </span>

                  <span
                    v-if="sub.isBilingual"
                    class="rounded-[6px] bg-[#E5B869]/15 px-2 py-0.5 font-medium text-[#F3D396]"
                  >
                    中英双语
                  </span>

                  <span class="rounded-[6px] border border-white/[0.07] px-2 py-0.5 text-[#A0A7B7]">
                    来源：{{ sub.providerName }}
                  </span>

                  <span
                    v-if="sub.downloadCount > 0"
                    class="inline-flex items-center gap-1 text-[#7E8597] tabular-nums"
                  >
                    <Download class="h-3 w-3" />
                    {{ formatDownloadCount(sub.downloadCount) }}
                  </span>
                </div>

                <p
                  v-if="sub.comment && sub.comment !== sub.name"
                  class="line-clamp-1 text-[11.5px] text-[#7E8597]"
                >
                  {{ sub.comment }}
                </p>
              </div>

              <div class="shrink-0">
                <button
                  type="button"
                  class="flex h-9 w-full items-center justify-center gap-1.5 rounded-[10px] px-3.5 text-xs font-medium transition-colors sm:w-auto"
                  :class="
                    downloadedMap[sub.id]
                      ? 'border border-[#4CC38A]/40 bg-[#4CC38A]/12 text-[#4CC38A]'
                      : 'gold-btn'
                  "
                  :disabled="Boolean(downloadingId) || Boolean(downloadedMap[sub.id])"
                  @click="handleDownloadSubtitle(sub)"
                >
                  <Loader2
                    v-if="downloadingId === sub.id"
                    class="h-3.5 w-3.5 animate-spin"
                  />
                  <Check
                    v-else-if="downloadedMap[sub.id]"
                    class="h-3.5 w-3.5"
                  />
                  <Download
                    v-else
                    class="h-3.5 w-3.5"
                  />
                  <span>
                    {{
                      downloadingId === sub.id
                        ? '正在下载...'
                        : downloadedMap[sub.id]
                          ? '已挂载到影库'
                          : '下载并挂载到影库'
                    }}
                  </span>
                </button>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>
