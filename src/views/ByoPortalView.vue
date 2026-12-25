<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import {
  CheckCircle2,
  Cloud,
  ExternalLink,
  Eye,
  EyeOff,
  HelpCircle,
  KeyRound,
  QrCode,
  RefreshCw,
  ShieldCheck,
  Trash2,
  X,
} from 'lucide-vue-next';
import {
  activeProfile,
  pushToast,
  updateActiveByoConfig,
} from '@/stores/appState';
import {
  bindByoCredential,
  getBuiltinDriveCatalog,
  labelForDrive,
  pollByoQrStatus,
  probeByoPortal,
  startByoQrScan,
  unbindByoDrive,
} from '@/services/byo';
import { openExternalUrl } from '@/services/platform';
import type {
  ByoBinding,
  ByoDriveCatalogItem,
  ByoDriveType,
  ByoQrSession,
} from '@/types/media';

const portalUrlInput = ref(activeProfile.value?.byoPortalUrl || '');
const accessCodeInput = ref(activeProfile.value?.byoAccessCode || '');

const checking = ref(false);
const connected = ref(false);
const serviceTitle = ref('尚未配置网盘挂盘服务');
const statusMessage = ref('配置自备网盘挂盘门户地址后，即可在此绑定全部 10 大主流个人网盘');
const portalPageUrl = ref('');
const driveCatalog = ref<ByoDriveCatalogItem[]>(getBuiltinDriveCatalog());
const bindings = ref<ByoBinding[]>([]);

type DriveFilterMode = 'all' | 'qr' | 'bound';
const driveFilter = ref<DriveFilterMode>('all');

const qrLoadingDrive = ref<ByoDriveType | null>(null);
const activeQr = ref<ByoQrSession | null>(null);
let pollTimer: number | null = null;

// Credential / Token Binding Modal State
const credentialModalDrive = ref<ByoDriveCatalogItem | null>(null);
const credAccountName = ref('');
const credPrimaryValue = ref('');
const credSecondaryValue = ref('');
const showPrimarySecret = ref(false);
const showSecondarySecret = ref(false);
const credSubmitting = ref(false);

const byoConfig = computed(() => ({
  portalUrl: portalUrlInput.value.trim(),
  accessCode: accessCodeInput.value.trim(),
  embyUserId: activeProfile.value?.userId,
  embyUsername: activeProfile.value?.username,
}));

const boundDriveSet = computed(() => {
  const set = new Set<string>();
  for (const b of bindings.value) {
    set.add(String(b.driveType).toLowerCase());
  }
  return set;
});

const qrSupportedCount = computed(() => driveCatalog.value.filter((d) => d.supportsQr).length);

const filteredDrives = computed(() => {
  if (driveFilter.value === 'qr') {
    return driveCatalog.value.filter((d) => d.supportsQr);
  }
  if (driveFilter.value === 'bound') {
    return driveCatalog.value.filter((d) => boundDriveSet.value.has(d.type));
  }
  return driveCatalog.value;
});

function stopPolling(): void {
  if (pollTimer !== null) {
    window.clearInterval(pollTimer);
    pollTimer = null;
  }
}

function closeQrModal(): void {
  stopPolling();
  activeQr.value = null;
}

function openCredentialModal(drive: ByoDriveCatalogItem): void {
  if (!portalUrlInput.value.trim()) {
    pushToast('info', '请先填写并保存网盘挂盘门户地址');
    return;
  }
  credentialModalDrive.value = drive;
  credAccountName.value = '';
  credPrimaryValue.value = '';
  credSecondaryValue.value = '';
  showPrimarySecret.value = false;
  showSecondarySecret.value = false;
}

function closeCredentialModal(): void {
  credentialModalDrive.value = null;
  credAccountName.value = '';
  credPrimaryValue.value = '';
  credSecondaryValue.value = '';
  showPrimarySecret.value = false;
  showSecondarySecret.value = false;
}

async function handleSaveAndCheck(): Promise<void> {
  updateActiveByoConfig(portalUrlInput.value, accessCodeInput.value);
  await checkPortal();
}

async function checkPortal(): Promise<void> {
  checking.value = true;
  try {
    const res = await probeByoPortal(byoConfig.value);
    connected.value = res.connected;
    serviceTitle.value = res.serviceTitle;
    statusMessage.value = res.message;
    portalPageUrl.value = res.portalPageUrl;
    driveCatalog.value = res.drives.length ? res.drives : getBuiltinDriveCatalog();
    bindings.value = res.bindings;
  } finally {
    checking.value = false;
  }
}

async function handleStartScan(drive: ByoDriveType): Promise<void> {
  if (!portalUrlInput.value.trim()) {
    pushToast('info', '请先填写并保存网盘挂盘门户地址');
    return;
  }
  stopPolling();
  qrLoadingDrive.value = drive;
  try {
    const res = await startByoQrScan(byoConfig.value, drive);
    if (!res.ok || !res.session) {
      pushToast('error', res.error || '生成二维码失败，您也可以点击“凭据绑定”手动接入');
      return;
    }
    activeQr.value = res.session;
    pollTimer = window.setInterval(async () => {
      if (!activeQr.value) {
        stopPolling();
        return;
      }
      const next = await pollByoQrStatus(byoConfig.value, activeQr.value);
      activeQr.value = next;
      if (next.status === 'confirmed') {
        stopPolling();
        pushToast('success', `${labelForDrive(next.driveType)} 扫码绑定成功`);
        await checkPortal();
      } else if (next.status === 'expired' || next.status === 'failed') {
        stopPolling();
      }
    }, 2500);
  } finally {
    qrLoadingDrive.value = null;
  }
}

async function handleSubmitCredential(): Promise<void> {
  const drive = credentialModalDrive.value;
  if (!drive) return;
  if (!credPrimaryValue.value.trim()) {
    pushToast('info', `请填写${drive.credentialInputLabel}`);
    return;
  }

  credSubmitting.value = true;
  try {
    const res = await bindByoCredential(byoConfig.value, {
      driveType: drive.type,
      accountName: credAccountName.value,
      credential: credPrimaryValue.value,
      secondaryValue: credSecondaryValue.value,
      secondaryFieldKey: drive.secondaryFieldKey,
    });
    if (res.ok) {
      pushToast('success', res.message || `${drive.name} 绑定成功`);
      closeCredentialModal();
      await checkPortal();
    } else {
      pushToast('error', res.error || '凭据绑定未通过，请核对填写内容后再试');
    }
  } finally {
    credSubmitting.value = false;
  }
}

async function handleUnbind(binding: ByoBinding): Promise<void> {
  const res = await unbindByoDrive(byoConfig.value, binding.id);
  if (res.ok) {
    pushToast('success', `已解除绑定：${binding.driveLabel}`);
    await checkPortal();
  } else {
    pushToast('error', res.error || '解绑失败');
  }
}

function handleOpenPortalWeb(): void {
  if (!portalPageUrl.value) return;
  openExternalUrl(portalPageUrl.value);
}

onMounted(() => {
  if (portalUrlInput.value.trim()) {
    checkPortal();
  }
});

onBeforeUnmount(() => {
  stopPolling();
  closeCredentialModal();
});
</script>

<template>
  <div class="mx-auto max-w-[1160px] space-y-6 px-5 pb-10 pt-2 sm:px-7">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h1 class="text-2xl font-semibold text-[#EEF0F5]">自备网盘挂载中心</h1>
        <p class="mt-1 text-xs text-[#8C93A4]">
          全面支持 10 大主流网盘，绑定个人网盘后，观影时将自动优先走您自己的高速通道
        </p>
      </div>
      <button
        v-if="portalPageUrl"
        type="button"
        class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
        @click="handleOpenPortalWeb"
      >
        <ExternalLink class="h-3.5 w-3.5 text-[#E5B869]" />
        <span>打开网页挂盘门户</span>
      </button>
    </div>

    <!-- Portal Connection Config -->
    <section class="cinema-surface space-y-4 rounded-[14px] p-5 sm:p-6">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 class="text-[15px] font-semibold text-[#EEF0F5]">{{ serviceTitle }}</h2>
          <p class="mt-0.5 text-xs text-[#8C93A4]">{{ statusMessage }}</p>
        </div>
        <span
          class="rounded-[6px] px-2.5 py-1 text-xs font-medium"
          :class="
            connected
              ? 'bg-[#4CC38A]/12 text-[#4CC38A]'
              : 'bg-white/[0.06] text-[#8C93A4]'
          "
        >
          {{ connected ? '已连通' : '未连接' }}
        </span>
      </div>

      <div class="grid grid-cols-1 gap-3 sm:grid-cols-5">
        <div class="sm:col-span-3">
          <label class="mb-1.5 block text-xs text-[#A0A7B7]">网盘挂盘门户地址</label>
          <input
            v-model="portalUrlInput"
            type="text"
            placeholder="例如 http://192.168.9.117:5116 或自备挂盘服务地址"
            class="cinema-input w-full rounded-[10px] px-3.5 py-2.5 text-sm"
          />
        </div>
        <div class="sm:col-span-2">
          <label class="mb-1.5 block text-xs text-[#A0A7B7]">访问口令（未设置留空）</label>
          <input
            v-model="accessCodeInput"
            type="password"
            placeholder="选填"
            class="cinema-input w-full rounded-[10px] px-3.5 py-2.5 text-sm"
          />
        </div>
      </div>

      <div class="flex flex-wrap items-center gap-2.5">
        <button
          type="button"
          class="gold-btn flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-xs"
          :disabled="checking"
          @click="handleSaveAndCheck"
        >
          <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin': checking }" />
          <span>{{ checking ? '检测连通中' : '保存并检测连通' }}</span>
        </button>
      </div>
    </section>

    <!-- Guide when not configured/connected -->
    <section
      v-if="!connected"
      class="rounded-[14px] border border-white/[0.07] bg-[#12151C]/60 p-5"
    >
      <div class="flex items-start gap-3">
        <HelpCircle class="mt-0.5 h-4 w-4 shrink-0 text-[#E5B869]" />
        <div class="space-y-1.5 text-xs leading-relaxed text-[#A0A7B7]">
          <p class="font-medium text-[#EEF0F5]">未接入挂盘门户时的使用说明</p>
          <p>1. 填写 CloudAutoStrm 主服务或自备网盘伴侣地址，再点击“保存并检测连通”。</p>
          <p>
            2. 连通后，下方 10 大网盘均支持快速绑定：115、夸克、123、阿里、百度、天翼、UC、迅雷支持一键扫码或凭据绑定；移动云盘与光鸭云盘支持令牌或账号凭据绑定。
          </p>
          <p>3. 暂不配置本页面不影响首页和片库的正常观影。</p>
        </div>
      </div>
    </section>

    <!-- Filter Bar for 10 Cloud Drives -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-wrap items-center gap-2">
        <button
          type="button"
          class="rounded-[9px] border px-3 py-1.5 text-xs font-medium tabular-nums transition-colors"
          :class="
            driveFilter === 'all'
              ? 'border-[#E5B869]/50 bg-[#181C26] text-[#F3D396]'
              : 'border-white/[0.06] bg-[#12151C] text-[#A0A7B7] hover:border-white/[0.14]'
          "
          @click="driveFilter = 'all'"
        >
          全部网盘（{{ driveCatalog.length }}）
        </button>
        <button
          type="button"
          class="rounded-[9px] border px-3 py-1.5 text-xs font-medium tabular-nums transition-colors"
          :class="
            driveFilter === 'qr'
              ? 'border-[#E5B869]/50 bg-[#181C26] text-[#F3D396]'
              : 'border-white/[0.06] bg-[#12151C] text-[#A0A7B7] hover:border-white/[0.14]'
          "
          @click="driveFilter = 'qr'"
        >
          支持一键扫码（{{ qrSupportedCount }}）
        </button>
        <button
          type="button"
          class="rounded-[9px] border px-3 py-1.5 text-xs font-medium tabular-nums transition-colors"
          :class="
            driveFilter === 'bound'
              ? 'border-[#E5B869]/50 bg-[#181C26] text-[#F3D396]'
              : 'border-white/[0.06] bg-[#12151C] text-[#A0A7B7] hover:border-white/[0.14]'
          "
          @click="driveFilter = 'bound'"
        >
          我已绑定（{{ boundDriveSet.size }}）
        </button>
      </div>
      <span class="text-xs text-[#7E8597]">所有登录信息均加密发送至您的自建门户</span>
    </div>

    <!-- All 10 Cloud Drive Cards -->
    <section
      v-if="filteredDrives.length > 0"
      class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3"
    >
      <div
        v-for="drive in filteredDrives"
        :key="drive.type"
        class="cinema-surface flex flex-col justify-between rounded-[14px] p-5 transition-colors"
        :class="boundDriveSet.has(drive.type) ? 'border-[#4CC38A]/30' : ''"
      >
        <div>
          <div class="flex items-center justify-between gap-2">
            <div class="flex items-center gap-2">
              <Cloud
                class="h-4 w-4 shrink-0"
                :class="boundDriveSet.has(drive.type) ? 'text-[#4CC38A]' : 'text-[#E5B869]'"
                :stroke-width="1.75"
              />
              <span class="text-[15px] font-semibold text-[#EEF0F5]">{{ drive.name }}</span>
            </div>

            <span
              v-if="boundDriveSet.has(drive.type)"
              class="shrink-0 rounded-[6px] bg-[#4CC38A]/14 px-2 py-0.5 text-[11px] font-medium text-[#4CC38A]"
            >
              已绑定
            </span>
            <span
              v-else
              class="shrink-0 rounded-[6px] bg-white/[0.05] px-2 py-0.5 text-[11px] text-[#949CAE]"
            >
              {{ drive.shortTag }}
            </span>
          </div>
          <p class="mt-2 text-xs leading-relaxed text-[#8C93A4]">{{ drive.subtitle }}</p>
        </div>

        <div class="mt-5 flex flex-wrap items-center gap-2">
          <button
            v-if="drive.supportsQr"
            type="button"
            class="flex flex-1 items-center justify-center gap-1.5 rounded-[10px] px-3 py-2 text-xs font-medium"
            :class="connected ? 'gold-btn' : 'ghost-btn'"
            :disabled="qrLoadingDrive === drive.type"
            @click="handleStartScan(drive.type)"
          >
            <QrCode class="h-3.5 w-3.5 shrink-0" />
            <span>{{ qrLoadingDrive === drive.type ? '生成中' : '一键扫码' }}</span>
          </button>

          <button
            type="button"
            class="flex items-center justify-center gap-1.5 rounded-[10px] px-3 py-2 text-xs font-medium"
            :class="
              drive.supportsQr
                ? 'ghost-btn shrink-0'
                : connected
                  ? 'gold-btn w-full'
                  : 'ghost-btn w-full'
            "
            @click="openCredentialModal(drive)"
          >
            <KeyRound class="h-3.5 w-3.5 shrink-0" />
            <span>{{ drive.supportsQr ? '凭据绑定' : drive.credentialModeLabel }}</span>
          </button>
        </div>
      </div>
    </section>

    <section
      v-else
      class="cinema-surface rounded-[14px] p-8 text-center text-xs text-[#8C93A4]"
    >
      当前筛选下暂无网盘，可切换回“全部网盘”选择并绑定
    </section>

    <!-- Bound Drives List -->
    <section class="cinema-surface space-y-3 rounded-[14px] p-5 sm:p-6">
      <h2 class="text-sm font-semibold text-[#EEF0F5] tabular-nums">
        已绑定的个人网盘（{{ bindings.length }}）
      </h2>

      <div v-if="bindings.length > 0" class="space-y-2.5">
        <div
          v-for="b in bindings"
          :key="b.id"
          class="flex items-center justify-between gap-3 rounded-[10px] border border-white/[0.06] bg-[#0F1218] px-4 py-3"
        >
          <div class="min-w-0">
            <p class="truncate text-sm font-medium text-[#EEF0F5]">
              {{ b.driveLabel }} · {{ b.accountName }}
            </p>
            <p class="mt-0.5 text-xs text-[#4CC38A]">已启用个人网盘播放直链</p>
          </div>
          <button
            type="button"
            class="ghost-btn flex shrink-0 items-center gap-1 rounded-[8px] px-3 py-1.5 text-xs text-[#F28488]"
            @click="handleUnbind(b)"
          >
            <Trash2 class="h-3.5 w-3.5" />
            <span>解绑</span>
          </button>
        </div>
      </div>

      <p v-else class="text-xs text-[#7E8597]">
        当前账号尚未查到已绑定的个人网盘，可在上方选择任意网盘扫码或填写凭据绑定
      </p>
    </section>

    <!-- Centered Obsidian-Gold QR Scan Modal -->
    <Teleport to="body">
      <div
        v-if="activeQr"
        class="fixed inset-0 z-[85] flex items-center justify-center bg-black/75 p-4 backdrop-blur-md"
        @click.self="closeQrModal"
      >
        <div
          class="cinema-glass flex w-full max-w-md flex-col items-center rounded-[24px] border border-[#E5B869]/25 p-6 text-center shadow-cinema sm:rounded-[28px]"
        >
          <div class="flex w-full items-center justify-between">
            <span class="text-sm font-semibold text-[#EEF0F5]">
              扫码绑定 · {{ labelForDrive(activeQr.driveType) }}
            </span>
            <button
              type="button"
              class="rounded-[8px] p-1.5 text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
              @click="closeQrModal"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <div class="mt-5 overflow-hidden rounded-[14px] border border-white/15 bg-white p-3.5">
            <img :src="activeQr.qrImageDataUrl" alt="网盘扫码二维码" class="h-52 w-52 object-contain" />
          </div>

          <p
            class="mt-4 flex items-center justify-center gap-1.5 text-sm font-medium"
            :class="{
              'text-[#4CC38A]': activeQr.status === 'confirmed',
              'text-[#F3D396]': activeQr.status === 'waiting' || activeQr.status === 'scanned',
              'text-[#F28488]': activeQr.status === 'expired' || activeQr.status === 'failed',
            }"
          >
            <CheckCircle2 v-if="activeQr.status === 'confirmed'" class="h-4 w-4 shrink-0" />
            <span>{{ activeQr.message }}</span>
          </p>

          <div class="mt-5 flex w-full gap-2.5">
            <button
              type="button"
              class="ghost-btn flex-1 rounded-[10px] py-2 text-xs"
              @click="handleStartScan(activeQr.driveType)"
            >
              刷新二维码
            </button>
            <button
              type="button"
              class="gold-btn flex-1 rounded-[10px] py-2 text-xs"
              @click="closeQrModal"
            >
              完成 / 关闭
            </button>
          </div>
        </div>
      </div>
    </Teleport>

    <!-- Centered Obsidian-Gold Credential / Token Binding Modal -->
    <Teleport to="body">
      <div
        v-if="credentialModalDrive"
        class="fixed inset-0 z-[85] flex items-center justify-center bg-black/75 p-4 backdrop-blur-md"
        @click.self="closeCredentialModal"
      >
        <div
          class="cinema-glass flex max-h-[86dvh] w-full max-w-lg flex-col overflow-hidden rounded-[24px] border border-[#E5B869]/25 shadow-cinema sm:rounded-[28px]"
        >
          <div class="flex items-center justify-between border-b border-white/[0.06] px-6 py-4">
            <div class="flex items-center gap-2.5">
              <div
                class="flex h-8 w-8 items-center justify-center rounded-[10px] bg-[#E5B869]/15 text-[#E5B869]"
              >
                <KeyRound class="h-4 w-4" />
              </div>
              <div>
                <h3 class="text-[15px] font-semibold text-[#EEF0F5]">
                  绑定 {{ credentialModalDrive.name }}
                </h3>
                <p class="mt-0.5 text-xs text-[#8C93A4]">
                  {{ credentialModalDrive.credentialModeLabel }}
                </p>
              </div>
            </div>
            <button
              type="button"
              class="rounded-[8px] p-1.5 text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
              @click="closeCredentialModal"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <div class="flex-1 space-y-4 overflow-y-auto px-6 py-5">
            <div class="flex items-start gap-2.5 rounded-[12px] border border-[#E5B869]/20 bg-[#E5B869]/[0.06] p-3.5">
              <ShieldCheck class="mt-0.5 h-4 w-4 shrink-0 text-[#E5B869]" />
              <p class="text-xs leading-relaxed text-[#D6DAE4]">
                {{ credentialModalDrive.credentialHelperTip }}
              </p>
            </div>

            <div>
              <label class="mb-1.5 block text-xs text-[#A0A7B7]">账号备注名称（选填）</label>
              <input
                v-model="credAccountName"
                type="text"
                placeholder="例如 我的主力盘（留空自动识别）"
                class="cinema-input w-full rounded-[10px] px-3.5 py-2.5 text-sm"
              />
            </div>

            <div>
              <label class="mb-1.5 block text-xs text-[#A0A7B7]">
                {{ credentialModalDrive.credentialInputLabel }}
              </label>
              <div class="relative">
                <input
                  v-model="credPrimaryValue"
                  :type="showPrimarySecret ? 'text' : 'password'"
                  autocomplete="off"
                  spellcheck="false"
                  :placeholder="credentialModalDrive.credentialPlaceholder"
                  class="cinema-input w-full rounded-[10px] py-2.5 pl-3.5 pr-10 text-sm"
                />
                <button
                  type="button"
                  class="absolute right-2.5 top-1/2 -translate-y-1/2 rounded-[6px] p-1 text-[#8C93A4] hover:text-[#EEF0F5]"
                  :title="showPrimarySecret ? '隐藏内容' : '显示核对'"
                  @click="showPrimarySecret = !showPrimarySecret"
                >
                  <EyeOff v-if="showPrimarySecret" class="h-4 w-4" />
                  <Eye v-else class="h-4 w-4" />
                </button>
              </div>
            </div>

            <div v-if="credentialModalDrive.secondaryFieldLabel">
              <label class="mb-1.5 block text-xs text-[#A0A7B7]">
                {{ credentialModalDrive.secondaryFieldLabel }}
              </label>
              <div class="relative">
                <input
                  v-model="credSecondaryValue"
                  :type="showSecondarySecret ? 'text' : 'password'"
                  autocomplete="off"
                  spellcheck="false"
                  :placeholder="credentialModalDrive.secondaryFieldPlaceholder || ''"
                  class="cinema-input w-full rounded-[10px] py-2.5 pl-3.5 pr-10 text-sm"
                />
                <button
                  type="button"
                  class="absolute right-2.5 top-1/2 -translate-y-1/2 rounded-[6px] p-1 text-[#8C93A4] hover:text-[#EEF0F5]"
                  :title="showSecondarySecret ? '隐藏内容' : '显示核对'"
                  @click="showSecondarySecret = !showSecondarySecret"
                >
                  <EyeOff v-if="showSecondarySecret" class="h-4 w-4" />
                  <Eye v-else class="h-4 w-4" />
                </button>
              </div>
            </div>
          </div>

          <div class="flex items-center justify-end gap-2.5 border-t border-white/[0.06] px-6 py-4">
            <button
              type="button"
              class="ghost-btn rounded-[10px] px-4 py-2 text-xs"
              :disabled="credSubmitting"
              @click="closeCredentialModal"
            >
              取消
            </button>
            <button
              type="button"
              class="gold-btn flex items-center gap-1.5 rounded-[10px] px-5 py-2 text-xs"
              :disabled="credSubmitting"
              @click="handleSubmitCredential"
            >
              <RefreshCw v-if="credSubmitting" class="h-3.5 w-3.5 animate-spin" />
              <span>{{ credSubmitting ? '验证保存中' : '确认加密绑定' }}</span>
            </button>
          </div>
        </div>
      </div>
    </Teleport>
  </div>
</template>
