<script setup lang="ts">
import { computed, ref } from 'vue';
import {
  CheckCircle2,
  LogIn,
  Moon,
  Play,
  Plus,
  Radio,
  RefreshCw,
  Sun,
  Trash2,
} from 'lucide-vue-next';
import {
  createId,
  enterSavedProfile,
  platformKind,
  profiles,
  pushToast,
  removeSavedProfile,
  resolvedTheme,
  saveAuthenticatedProfile,
  toggleTheme,
} from '@/stores/appState';
import { authenticateByName, normalizeBaseUrl, pingEmbyLine } from '@/services/emby';
import type { EdgeLine } from '@/types/media';

interface DraftLine {
  id: string;
  name: string;
  url: string;
}

const isDesktopWindow = computed(() => platformKind.value === 'windows');

const profileName = ref('');
const username = ref('');
const password = ref('');
const draftLines = ref<DraftLine[]>([
  { id: createId('line'), name: '家里直连', url: 'http://192.168.9.117:8097' },
  { id: createId('line'), name: '阿里云边缘', url: 'http://139.224.169.65:8097' },
]);
const selectedLineId = ref<string>(draftLines.value[0].id);

const submitting = ref(false);
const testingLineId = ref<string | null>(null);
const pingResults = ref<Record<string, { ok: boolean; text: string }>>({});
const errorBanner = ref('');

const presets = [
  { name: '家里直连', url: 'http://192.168.9.117:8097' },
  { name: '阿里云边缘', url: 'http://139.224.169.65:8097' },
  { name: '美西边缘', url: 'https://us-west.example.com:8097' },
];

const selectedLine = computed(() => {
  return draftLines.value.find((l) => l.id === selectedLineId.value) || draftLines.value[0];
});

function addPresetLine(preset: { name: string; url: string }): void {
  const existing = draftLines.value.find((l) => l.url.trim() === preset.url);
  if (existing) {
    selectedLineId.value = existing.id;
    return;
  }
  const next: DraftLine = { id: createId('line'), name: preset.name, url: preset.url };
  draftLines.value.push(next);
  selectedLineId.value = next.id;
}

function addBlankLine(): void {
  const next: DraftLine = {
    id: createId('line'),
    name: `备用线路 ${draftLines.value.length + 1}`,
    url: '',
  };
  draftLines.value.push(next);
  selectedLineId.value = next.id;
}

function removeDraftLine(id: string): void {
  if (draftLines.value.length <= 1) return;
  draftLines.value = draftLines.value.filter((l) => l.id !== id);
  if (selectedLineId.value === id) {
    selectedLineId.value = draftLines.value[0].id;
  }
}

async function testDraftLine(line: DraftLine): Promise<void> {
  if (!line.url.trim()) {
    pushToast('info', '请先填写这条线路的访问地址');
    return;
  }
  testingLineId.value = line.id;
  try {
    const res = await pingEmbyLine(line.url);
    if (res.ok) {
      pingResults.value[line.id] = {
        ok: true,
        text: `${res.serverName || '已连通'} · ${res.ms} ms`,
      };
      if (!profileName.value.trim() && res.serverName) {
        profileName.value = res.serverName;
      }
    } else {
      pingResults.value[line.id] = {
        ok: false,
        text: res.error || '暂时连不上',
      };
    }
  } finally {
    testingLineId.value = null;
  }
}

async function handleLogin(): Promise<void> {
  errorBanner.value = '';
  const target = selectedLine.value;
  const cleanUrl = normalizeBaseUrl(target?.url || '');
  if (!cleanUrl) {
    errorBanner.value = '请先填写所选线路的观影服务地址';
    return;
  }
  if (!username.value.trim()) {
    errorBanner.value = '请输入登录账号名';
    return;
  }

  submitting.value = true;
  try {
    const auth = await authenticateByName(cleanUrl, username.value.trim(), password.value);
    if (!auth.ok || !auth.accessToken || !auth.userId) {
      errorBanner.value = auth.error || '登录失败，请检查账号、密码或线路地址';
      return;
    }

    const ping = await pingEmbyLine(cleanUrl);
    const validLines: EdgeLine[] = draftLines.value
      .map((l) => ({
        id: l.id,
        name: l.name.trim() || '默认线路',
        url: normalizeBaseUrl(l.url),
      }))
      .filter((l) => Boolean(l.url));

    if (!validLines.some((l) => l.id === target.id)) {
      validLines.unshift({
        id: target.id,
        name: target.name.trim() || '默认线路',
        url: cleanUrl,
      });
    }

    const finalServerName = profileName.value.trim() || ping.serverName || '我的私人影库';

    saveAuthenticatedProfile({
      id: createId('srv'),
      name: finalServerName,
      username: auth.username || username.value.trim(),
      userId: auth.userId,
      accessToken: auth.accessToken,
      serverId: auth.serverId || '',
      serverName: ping.serverName || finalServerName,
      lines: validLines,
      activeLineId: target.id,
      lastLoginAt: Date.now(),
    });
    pushToast('success', `已登录影库：${finalServerName}`);
  } finally {
    submitting.value = false;
  }
}
</script>

<template>
  <div class="app-canvas relative flex h-dvh w-full flex-col overflow-hidden text-[#EEF0F5]">
    <!-- Integrated 38px frameless Windows drag bar -->
    <div
      v-if="isDesktopWindow"
      class="app-drag flex h-[38px] shrink-0 items-center bg-transparent pl-5 pr-[148px]"
    >
      <div class="flex items-center gap-2 text-[11px] text-[#788092]">
        <Play class="h-3 w-3 fill-[#E5B869] text-[#E5B869]" />
        <span>CloudAutoStrm 影院</span>
      </div>
    </div>

    <!-- Diffused Ambient Vignette -->
    <div
      class="login-vignette pointer-events-none fixed inset-x-0 top-0 h-80 bg-[radial-gradient(ellipse_at_top,rgba(229,184,105,0.08),transparent_68%)]"
    />

    <div
      class="safe-pt-page safe-pb-page safe-px relative z-10 flex-1 overflow-y-auto sm:px-6 sm:py-10"
    >
      <div class="mx-auto w-full max-w-[920px]">
        <!-- Floating Brand Header & Circular Glass Theme Toggle -->
        <div class="mb-7 flex items-center justify-between gap-3.5">
          <div class="flex min-w-0 items-center gap-3.5">
            <div
              class="glass-nav flex h-12 w-12 shrink-0 items-center justify-center rounded-[16px]"
            >
              <Play class="ml-0.5 h-5 w-5 fill-[#E5B869] text-[#E5B869]" />
            </div>
            <div class="min-w-0">
              <h1 class="truncate text-xl font-semibold tracking-tight text-[#EEF0F5] sm:text-2xl">
                连接我的私享影院
              </h1>
              <p class="mt-0.5 text-[13px] text-[#8C93A4]">
                支持多条观影线路秒切换、本机播放器直连与自备网盘扫码
              </p>
            </div>
          </div>

          <button
            type="button"
            class="glass-nav flex h-10 w-10 shrink-0 items-center justify-center rounded-full text-[#EEF0F5] transition-transform duration-150 hover:border-[#E5B869]/40 active:scale-95"
            :title="resolvedTheme === 'dark' ? '切换为浅暖石白（浅色）' : '切换为深邃黑曜石（暗色）'"
            :aria-label="resolvedTheme === 'dark' ? '切换浅色外观' : '切换暗色外观'"
            @click="toggleTheme()"
          >
            <Sun v-if="resolvedTheme === 'dark'" class="h-[18px] w-[18px] text-[#E5B869]" />
            <Moon v-else class="h-[18px] w-[18px] text-[#E5B869]" />
          </button>
        </div>

        <!-- Saved Profiles Glass Card -->
        <div v-if="profiles.length > 0" class="glass-surface mb-6 rounded-[24px] p-5 sm:p-6">
          <p class="mb-3.5 text-xs font-medium text-[#8C93A4]">最近登录的影库</p>
          <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <div
              v-for="prof in profiles"
              :key="prof.id"
              class="glass-well flex items-center justify-between gap-3 rounded-[16px] px-4 py-3 transition-colors hover:border-[#E5B869]/35"
            >
              <button
                type="button"
                class="min-w-0 flex-1 text-left"
                @click="enterSavedProfile(prof.id)"
              >
                <p class="truncate text-sm font-medium text-[#EEF0F5]">{{ prof.name }}</p>
                <p class="mt-0.5 truncate text-xs text-[#7E8597] tabular-nums">
                  {{ prof.username }} · {{ prof.lines.length }} 条线路
                </p>
              </button>
              <div class="flex shrink-0 items-center gap-1.5">
                <button
                  type="button"
                  class="solid-cta rounded-full px-3.5 py-1.5 text-xs"
                  @click="enterSavedProfile(prof.id)"
                >
                  进入
                </button>
                <button
                  type="button"
                  class="rounded-full p-1.5 text-[#6F7687] transition-colors hover:bg-[#E5484D]/12 hover:text-[#F28488]"
                  title="移除记录"
                  @click="removeSavedProfile(prof.id)"
                >
                  <Trash2 class="h-4 w-4" />
                </button>
              </div>
            </div>
          </div>
        </div>

        <!-- New Login Frosted Glass Card -->
        <div class="glass-surface rounded-[26px] p-5 sm:p-7">
          <div class="grid grid-cols-1 gap-7 lg:grid-cols-5">
            <!-- Left: Multi-line Setup -->
            <div class="space-y-4 lg:col-span-3">
              <div class="flex items-center justify-between gap-2">
                <div>
                  <h2 class="text-[15px] font-semibold text-[#EEF0F5]">配置观影线路</h2>
                  <p class="mt-0.5 text-xs text-[#8C93A4]">
                    可同时填写家里直连与云端加速节点，登录后随时一键换线
                  </p>
                </div>
                <button
                  type="button"
                  class="glass-pill flex shrink-0 items-center gap-1 rounded-full px-3 py-1.5 text-xs font-medium text-[#D6DAE4] transition-transform duration-150 hover:border-[#E5B869]/35 active:scale-95"
                  @click="addBlankLine"
                >
                  <Plus class="h-3.5 w-3.5" />
                  <span>加一条</span>
                </button>
              </div>

              <!-- Quick Presets -->
              <div class="flex flex-wrap items-center gap-2">
                <span class="text-xs text-[#6F7687]">常用模板</span>
                <button
                  v-for="p in presets"
                  :key="p.name"
                  type="button"
                  class="glass-pill rounded-full px-3 py-1 text-xs text-[#D6DAE4] transition-transform duration-150 hover:border-[#E5B869]/35 active:scale-95"
                  @click="addPresetLine(p)"
                >
                  {{ p.name }}
                </button>
              </div>

              <!-- Draft Lines -->
              <div class="space-y-3">
                <div
                  v-for="line in draftLines"
                  :key="line.id"
                  class="rounded-[18px] p-3.5 transition-all duration-200"
                  :class="
                    selectedLineId === line.id
                      ? 'glass-well-active'
                      : 'glass-well hover:border-white/[0.14]'
                  "
                >
                  <div class="flex flex-wrap items-center justify-between gap-2">
                    <button
                      type="button"
                      class="flex items-center gap-1.5 text-xs font-medium"
                      :class="selectedLineId === line.id ? 'text-[#E5B869]' : 'text-[#8C93A4]'"
                      @click="selectedLineId = line.id"
                    >
                      <Radio class="h-3.5 w-3.5" />
                      <span>{{ selectedLineId === line.id ? '当前登录线路' : '设为登录线路' }}</span>
                    </button>

                    <div class="flex items-center gap-1.5">
                      <button
                        type="button"
                        class="glass-pill flex items-center gap-1 rounded-full px-2.5 py-1 text-[11px] font-medium text-[#D6DAE4] transition-transform active:scale-95"
                        :disabled="testingLineId === line.id"
                        @click="testDraftLine(line)"
                      >
                        <RefreshCw
                          class="h-3 w-3"
                          :class="{ 'animate-spin text-[#E5B869]': testingLineId === line.id }"
                        />
                        <span>{{ testingLineId === line.id ? '测速中' : '测速' }}</span>
                      </button>
                      <button
                        v-if="draftLines.length > 1"
                        type="button"
                        class="rounded-full p-1 text-[#6F7687] transition-colors hover:bg-[#E5484D]/12 hover:text-[#F28488]"
                        @click="removeDraftLine(line.id)"
                      >
                        <Trash2 class="h-3.5 w-3.5" />
                      </button>
                    </div>
                  </div>

                  <div class="mt-2.5 grid grid-cols-1 gap-2 sm:grid-cols-3">
                    <input
                      v-model="line.name"
                      type="text"
                      placeholder="线路名称"
                      class="cinema-input rounded-[12px] px-3 py-2 text-sm sm:col-span-1"
                    />
                    <input
                      v-model="line.url"
                      type="text"
                      placeholder="例如 http://192.168.9.117:8097"
                      class="cinema-input rounded-[12px] px-3 py-2 text-sm sm:col-span-2"
                    />
                  </div>

                  <p
                    v-if="pingResults[line.id]"
                    class="mt-2 flex items-center gap-1.5 text-xs tabular-nums"
                    :class="pingResults[line.id].ok ? 'text-[#4CC38A]' : 'text-[#F28488]'"
                  >
                    <CheckCircle2 v-if="pingResults[line.id].ok" class="h-3.5 w-3.5" />
                    <span>{{ pingResults[line.id].text }}</span>
                  </p>
                </div>
              </div>
            </div>

            <!-- Right: Account Login -->
            <div
              class="flex flex-col justify-between space-y-4 border-t border-white/[0.08] pt-6 lg:col-span-2 lg:border-l lg:border-t-0 lg:pl-7 lg:pt-0"
            >
              <div class="space-y-4">
                <div>
                  <h2 class="text-[15px] font-semibold text-[#EEF0F5]">输入观影账号</h2>
                  <p class="mt-0.5 text-xs text-[#8C93A4]">填写影库中创建的用户名与密码</p>
                </div>

                <div>
                  <label class="mb-1.5 block text-xs text-[#A0A7B7]">影库备注名（选填）</label>
                  <input
                    v-model="profileName"
                    type="text"
                    placeholder="例如：家庭影院"
                    class="cinema-input w-full rounded-[12px] px-3.5 py-2.5 text-sm"
                  />
                </div>

                <div>
                  <label class="mb-1.5 block text-xs text-[#A0A7B7]">用户名</label>
                  <input
                    v-model="username"
                    type="text"
                    autocomplete="username"
                    placeholder="请输入账号名"
                    class="cinema-input w-full rounded-[12px] px-3.5 py-2.5 text-sm"
                  />
                </div>

                <div>
                  <label class="mb-1.5 block text-xs text-[#A0A7B7]">密码（无密码可留空）</label>
                  <input
                    v-model="password"
                    type="password"
                    autocomplete="current-password"
                    placeholder="请输入密码"
                    class="cinema-input w-full rounded-[12px] px-3.5 py-2.5 text-sm"
                    @keyup.enter="handleLogin"
                  />
                </div>

                <div
                  v-if="errorBanner"
                  class="rounded-[14px] border border-[#E5484D]/30 bg-[#E5484D]/10 px-3.5 py-2.5 text-xs leading-relaxed text-[#FAD4D6]"
                >
                  {{ errorBanner }}
                </div>
              </div>

              <button
                type="button"
                class="solid-cta flex h-11 w-full items-center justify-center gap-2 rounded-full px-5 text-sm"
                :disabled="submitting"
                @click="handleLogin"
              >
                <LogIn class="h-4 w-4" />
                <span>{{ submitting ? '正在连接影库' : '登录进入影院' }}</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>
