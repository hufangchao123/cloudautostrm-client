<script setup lang="ts">
import { ref, watch } from 'vue';
import { Check, Lock, Plus, RefreshCw, Trash2, Unlock, X, Zap } from 'lucide-vue-next';
import {
  activeLine,
  activeProfile,
  addLineToActiveProfile,
  latencies,
  measureAllActiveLines,
  pushToast,
  removeLineFromActiveProfile,
  showLineModal,
  switchActiveLine,
} from '@/stores/appState';
import {
  autoSelectFastest,
  lockedLineId,
  selectFastestHealthyLine,
  setAutoSelectFastest,
  toggleLockLine,
} from '@/composables/useSmartRouting';

const newName = ref('');
const newUrl = ref('');
const testing = ref(false);

const quickPresets = [
  { name: '家里直连', url: 'http://192.168.9.117:8097' },
  { name: '阿里云边缘', url: 'http://139.224.169.65:8097' },
  { name: '美西边缘', url: 'https://us-west.example.com:8097' },
];

watch(showLineModal, (open) => {
  if (open) {
    runSpeedTest();
  }
});

async function runSpeedTest(): Promise<void> {
  if (testing.value) return;
  testing.value = true;
  try {
    await measureAllActiveLines();
  } finally {
    testing.value = false;
  }
}

function applyPreset(preset: { name: string; url: string }): void {
  newName.value = preset.name;
  newUrl.value = preset.url;
}

function handleAddLine(): void {
  const name = newName.value.trim();
  const url = newUrl.value.trim();
  if (!name || !url) {
    pushToast('info', '请填写线路名称和访问地址');
    return;
  }
  const added = addLineToActiveProfile(name, url);
  if (added) {
    newName.value = '';
    newUrl.value = '';
    pushToast('success', `已新增线路：${added.name}`);
    runSpeedTest();
  }
}

function handlePickLine(lineId: string): void {
  switchActiveLine(lineId);
  showLineModal.value = false;
}

async function handlePickFastest(): Promise<void> {
  if (testing.value) return;
  testing.value = true;
  try {
    const best = await selectFastestHealthyLine({ silent: false, force: true });
    if (best) {
      pushToast('success', `已切换至当前最快线路：${best.name}`);
      showLineModal.value = false;
    } else {
      pushToast('info', '暂未检测到更快的可用线路');
    }
  } finally {
    testing.value = false;
  }
}

function handleToggleLock(lineId: string, lineName: string): void {
  const locked = toggleLockLine(lineId);
  pushToast('info', locked ? `已锁定使用「${lineName}」，不再自动切线` : '已解除线路锁定');
}
</script>

<template>
  <Teleport to="body">
    <div
      v-if="showLineModal"
      class="fixed inset-0 z-[92] flex items-center justify-center bg-black/55 p-4 backdrop-blur-md"
      @click.self="showLineModal = false"
    >
      <div
        class="modal-surface flex max-h-[86dvh] w-full max-w-xl flex-col overflow-hidden rounded-[26px]"
      >
        <!-- Modal Header -->
        <div class="flex items-center justify-between border-b border-white/[0.08] px-6 py-4">
          <div>
            <h3 class="text-[16px] font-semibold tracking-tight text-[#EEF0F5]">切换观影线路</h3>
            <p class="mt-0.5 text-xs text-[#8C93A4]">
              切换线路无需重新登录，所有片源地址会自动切换至新节点
            </p>
          </div>
          <button
            type="button"
            aria-label="关闭切换线路弹窗"
            class="glass-pill flex h-8 w-8 shrink-0 items-center justify-center rounded-full text-[#8C93A4] transition-all hover:text-[#EEF0F5] active:scale-95"
            @click="showLineModal = false"
          >
            <X class="h-4 w-4" />
          </button>
        </div>

        <div class="flex-1 space-y-5 overflow-y-auto px-6 py-5">
          <!-- Smart Auto-Routing Strip -->
          <div
            class="glass-well flex flex-wrap items-center justify-between gap-3 rounded-[18px] px-4 py-3.5"
          >
            <div class="min-w-0">
              <p class="text-[13px] font-medium text-[#EEF0F5]">启动与切换网络时自动选最快线路</p>
              <p class="mt-0.5 text-[11.5px] text-[#7E8597]">
                {{
                  lockedLineId
                    ? '当前已手动锁定指定线路，解锁后恢复自动优选'
                    : '在家自动走内网直连，出门自动切低延迟边缘节点'
                }}
              </p>
            </div>
            <div class="flex items-center gap-2">
              <button
                type="button"
                class="glass-pill flex items-center gap-1 rounded-full px-3 py-1.5 text-xs font-medium text-[#F3D396] transition-transform hover:border-[#E5B869]/40 active:scale-95"
                :disabled="testing"
                @click="handlePickFastest"
              >
                <Zap class="h-3.5 w-3.5 text-[#E5B869]" />
                <span>一键选最快</span>
              </button>
              <button
                type="button"
                class="rounded-full border px-3 py-1.5 text-xs font-semibold transition-all active:scale-95"
                :class="
                  autoSelectFastest
                    ? 'border-[#E5B869]/50 bg-[#E5B869]/15 text-[#E5B869]'
                    : 'border-white/[0.1] bg-white/[0.04] text-[#8C93A4]'
                "
                @click="setAutoSelectFastest(!autoSelectFastest)"
              >
                {{ autoSelectFastest ? '已开启' : '已关闭' }}
              </button>
            </div>
          </div>

          <!-- Existing lines -->
          <div class="space-y-2.5">
            <div class="flex items-center justify-between">
              <span class="text-xs font-medium text-[#8C93A4] tabular-nums">
                当前影库线路（{{ activeProfile?.lines.length || 0 }}）
              </span>
              <button
                type="button"
                class="glass-pill flex items-center gap-1.5 rounded-full px-3 py-1.5 text-xs font-medium text-[#D6DAE4] transition-transform hover:border-[#E5B869]/35 active:scale-95"
                :disabled="testing"
                @click="runSpeedTest"
              >
                <RefreshCw
                  class="h-3.5 w-3.5"
                  :class="{ 'animate-spin text-[#E5B869]': testing }"
                />
                <span>{{ testing ? '测速中' : '全部测速' }}</span>
              </button>
            </div>

            <div
              v-for="line in activeProfile?.lines || []"
              :key="line.id"
              class="flex items-center justify-between gap-3 rounded-[16px] px-4 py-3 transition-all duration-200"
              :class="
                activeLine?.id === line.id
                  ? 'glass-well-active'
                  : 'glass-well hover:border-white/[0.14]'
              "
            >
              <button
                type="button"
                class="min-w-0 flex-1 text-left"
                @click="handlePickLine(line.id)"
              >
                <div class="flex items-center gap-2">
                  <span class="truncate text-sm font-semibold text-[#EEF0F5]">{{ line.name }}</span>
                  <span
                    v-if="activeLine?.id === line.id"
                    class="inline-flex items-center gap-1 rounded-full bg-[#E5B869]/15 px-2 py-0.5 text-[11px] font-semibold text-[#E5B869]"
                  >
                    <Check class="h-3 w-3" /> 使用中
                  </span>
                </div>
                <p class="mt-0.5 truncate text-xs text-[#7E8597]">{{ line.url }}</p>
              </button>

              <div class="flex shrink-0 items-center gap-1.5">
                <span
                  v-if="latencies[line.id]"
                  class="rounded-full px-2.5 py-0.5 text-xs font-medium tabular-nums"
                  :class="
                    latencies[line.id].ok
                      ? (latencies[line.id].ms || 0) < 150
                        ? 'bg-[#4CC38A]/12 text-[#4CC38A]'
                        : 'bg-[#E5B869]/15 text-[#F3D396]'
                      : 'bg-[#E5484D]/12 text-[#F28488]'
                  "
                >
                  {{ latencies[line.id].ok ? `${latencies[line.id].ms} ms` : '暂不可达' }}
                </span>

                <button
                  type="button"
                  class="rounded-full p-1.5 transition-colors"
                  :class="
                    lockedLineId === line.id
                      ? 'bg-[#E5B869]/15 text-[#E5B869]'
                      : 'text-[#6F7687] hover:bg-white/[0.08] hover:text-[#EEF0F5]'
                  "
                  :title="lockedLineId === line.id ? '点击解除线路锁定' : '锁定此线路（不自动切线）'"
                  @click.stop="handleToggleLock(line.id, line.name)"
                >
                  <Lock v-if="lockedLineId === line.id" class="h-3.5 w-3.5" />
                  <Unlock v-else class="h-3.5 w-3.5" />
                </button>

                <button
                  v-if="(activeProfile?.lines.length || 0) > 1"
                  type="button"
                  class="rounded-full p-1.5 text-[#6F7687] transition-colors hover:bg-[#E5484D]/12 hover:text-[#F28488]"
                  title="删除此线路"
                  @click.stop="removeLineFromActiveProfile(line.id)"
                >
                  <Trash2 class="h-3.5 w-3.5" />
                </button>
              </div>
            </div>
          </div>

          <!-- Add new line -->
          <div class="glass-well rounded-[18px] p-4">
            <p class="text-[13px] font-semibold text-[#EEF0F5]">添加新的观影线路</p>
            <p class="mt-0.5 text-xs text-[#7E8597]">选择常用模板快速填入，再按实际地址调整</p>

            <div class="mt-3 flex flex-wrap gap-2">
              <button
                v-for="preset in quickPresets"
                :key="preset.name"
                type="button"
                class="glass-pill rounded-full px-3 py-1 text-xs text-[#D6DAE4] transition-transform hover:border-[#E5B869]/35 active:scale-95"
                @click="applyPreset(preset)"
              >
                + {{ preset.name }}
              </button>
            </div>

            <div class="mt-3 grid grid-cols-1 gap-2.5 sm:grid-cols-3">
              <input
                v-model="newName"
                type="text"
                placeholder="线路名，如 阿里云边缘"
                class="cinema-input rounded-[12px] px-3 py-2 text-sm sm:col-span-1"
              />
              <input
                v-model="newUrl"
                type="text"
                placeholder="地址，如 http://139.224.169.65:8097"
                class="cinema-input rounded-[12px] px-3 py-2 text-sm sm:col-span-2"
                @keyup.enter="handleAddLine"
              />
            </div>

            <button
              type="button"
              class="solid-cta mt-3.5 flex h-10 w-full items-center justify-center gap-1.5 rounded-full px-4 text-sm"
              @click="handleAddLine"
            >
              <Plus class="h-4 w-4" />
              <span>保存到当前影库</span>
            </button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>
