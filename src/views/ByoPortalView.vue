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
  <div class="safe-pb-page mx-auto max-w-[1160px] space-y-6 px-4 pb-12 pt-2 sm:px-7">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h1 class="text-2xl font-semibold tracking-tight text-[#EEF0F5]">自备网盘挂载中心</h1>
        <p class="mt-1 text-xs text-[#8C93A4]">
          全面支持 10 大主流网盘，绑定个人网盘后，观影时将自动优先走您自己的高速通道
        </p>
      </div>
      <button
        v-if="portalPageUrl"
        type="button"
        class="glass-pill flex h-9 items-center gap-1.5 rounded-full px-4 text-xs font-medium"
        @click="handleOpenPortalWeb"
      >
        <ExternalLink class="h-3.5 w-3.5 text-[#E5B869]" />
        <span>打开网页挂盘门户</span>
      </button>
    </div>

    <!-- Portal Connection Config Glass Card -->
    <section class="glass-panel space-y-4 rounded-[24px] p-5 sm:rounded-[26px] sm:p-6">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 class="text-[15px] font-semibold text-[#EEF0F5]">{{ serviceTitle }}</h2>
          <p class="mt-0.5 text-xs text-[#8C93A4]">{{ statusMessage }}</p>
        </div>
        <span
          class="rounded-full px-3 py-1 text-xs font-medium"
          :class="
            connected
              ? 'bg-[#4CC38A]/14 text-[#4CC38A]'
              : 'glass-tag text-[#8C93A4]'
          "
        >
          {{ connected ? '已连通' : '未连接' }}
        </span>
      </div>

      <div class="grid grid-cols-1 gap-3.5 sm:grid-cols-5">
        <div class="sm:col-span-3">
          <label class="mb-1.5 block text-xs font-medium text-[#A0A7B7]">网盘挂盘门户地址</label>
          <input
            v-model="portalUrlInput"
            type="text"
            placeholder="例如 http://192.168.9.117:5116 或自备挂盘服务地址"
            class="glass-input w-full rounded-[14px] px-4 py-2.5 text-sm"
          />
        </div>
        <div class="sm:col-span-2">
          <label class="mb-1.5 block text-xs font-medium text-[#A0A7B7]">访问口令（未设置留空）</label>
          <input
            v-model="accessCodeInput"
            type="password"
            placeholder="选填"
            class="glass-input w-full rounded-[14px] px-4 py-2.5 text-sm"
          />
        </div>
      </div>

      <div class="flex flex-wrap items-center gap-2.5 pt-0.5">
        <button
          type="button"
          class="gold-btn flex h-10 items-center gap-1.5 rounded-full px-5 text-xs font-semibold"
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
      class="glass-panel rounded-[22px] p-5"
    >
      <div class="flex items-start gap-3">
        <div
          class="mt-0.5 flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-[#E5B869]/15 text-[#E5B869]"
        >
          <HelpCircle class="h-4 w-4" />
        </div>
        <div class="space-y-1.5 text-xs leading-relaxed text-[#A0A7B7]">
          <p class="font-semibold text-[#EEF0F5]">未接入挂盘门户时的使用说明</p>
          <p>1. 填写 CloudAutoStrm 主服务或自备网盘伴侣地址，再点击“保存并检测连通”。</p>
          <p>
            2. 连通后，下方 10 大网盘均支持快速绑定：115、夸克、123、阿里、百度、天翼、UC、迅雷支持一键扫码或凭据绑定；移动云盘与光鸭云盘支持令牌或账号凭据绑定。
          </p>
          <p>3. 暂不配置本页面不影响首页和片库的正常观影。</p>
        </div>
      </div>
    </section>

    <!-- Filter Bar for 10 Cloud Drives (single-row horizontal scroll on mobile) -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div
        class="no-scrollbar -mx-4 flex flex-nowrap items-center gap-2 overflow-x-auto px-4 pb-0.5 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0"
      >
        <button
          type="button"
          class="shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium tabular-nums transition-all duration-150"
          :class="driveFilter === 'all' ? 'glass-pill-active font-semibold' : 'glass-pill'"
          @click="driveFilter = 'all'"
        >
          全部网盘（{{ driveCatalog.length }}）
        </button>
        <button
          type="button"
          class="shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium tabular-nums transition-all duration-150"
          :class="driveFilter === 'qr' ? 'glass-pill-active font-semibold' : 'glass-pill'"
          @click="driveFilter = 'qr'"
        >
          支持一键扫码（{{ qrSupportedCount }}）
        </button>
        <button
          type="button"
          class="shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium tabular-nums transition-all duration-150"
          :class="driveFilter === 'bound' ? 'glass-pill-active font-semibold' : 'glass-pill'"
          @click="driveFilter = 'bound'"
        >
          我已绑定（{{ boundDriveSet.size }}）
        </button>
      </div>
      <span class="text-xs text-[#7E8597]">所有登录信息均加密发送至您的自建门户</span>
    </div>

    <!-- All 10 Cloud Drive Frosted Glass Cards -->
    <section
      v-if="filteredDrives.length > 0"
      class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3"
    >
      <div
        v-for="drive in filteredDrives"
        :key="drive.type"
        class="glass-panel flex flex-col justify-between rounded-[22px] p-5 transition-all duration-150 hover:-translate-y-0.5"
        :class="boundDriveSet.has(drive.type) ? 'glass-card-bound' : ''"
      >
        <div>
          <div class="flex items-center justify-between gap-2">
            <div class="flex min-w-0 items-center gap-2.5">
              <div
                class="flex h-9 w-9 shrink-0 items-center justify-center rounded-[12px]"
                :class="
                  boundDriveSet.has(drive.type)
                    ? 'bg-[#4CC38A]/14 text-[#4CC38A]'
                    : 'bg-[#E5B869]/14 text-[#E5B869]'
                "
              >
                <Cloud class="h-4 w-4" :stroke-width="1.8" />
              </div>
              <span class="truncate text-[15px] font-semibold text-[#EEF0F5]">{{ drive.name }}</span>
            </div>

            <span
              v-if="boundDriveSet.has(drive.type)"
              class="shrink-0 rounded-full bg-[#4CC38A]/14 px-2.5 py-0.5 text-[11px] font-medium text-[#4CC38A]"
            >
              已绑定
            </span>
            <span
              v-else
              class="glass-tag shrink-0 rounded-full px-2.5 py-0.5 text-[11px] text-[#949CAE]"
            >
              {{ drive.shortTag }}
            </span>
          </div>
          <p class="mt-2.5 text-xs leading-relaxed text-[#8C93A4]">{{ drive.subtitle }}</p>
        </div>

        <div class="mt-5 flex flex-wrap items-center gap-2">
          <button
            v-if="drive.supportsQr"
            type="button"
            class="flex h-9 flex-1 items-center justify-center gap-1.5 rounded-full px-3.5 text-xs font-semibold"
            :class="connected ? 'gold-btn' : 'glass-pill font-medium'"
            :disabled="qrLoadingDrive === drive.type"
            @click="handleStartScan(drive.type)"
          >
            <QrCode class="h-3.5 w-3.5 shrink-0" />
            <span>{{ qrLoadingDrive === drive.type ? '生成中' : '一键扫码' }}</span>
          </button>

          <button
            type="button"
            class="flex h-9 items-center justify-center gap-1.5 rounded-full px-3.5 text-xs"
            :class="
              drive.supportsQr
                ? 'glass-pill shrink-0 font-medium'
                : connected
                  ? 'gold-btn w-full font-semibold'
                  : 'glass-pill w-full font-medium'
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
      class="glass-panel rounded-[22px] p-8 text-center text-xs text-[#8C93A4]"
    >
      当前筛选下暂无网盘，可切换回“全部网盘”选择并绑定
    </section>

    <!-- Bound Drives List -->
    <section class="glass-panel space-y-3.5 rounded-[24px] p-5 sm:rounded-[26px] sm:p-6">
      <h2 class="text-sm font-semibold text-[#EEF0F5] tabular-nums">
        已绑定的个人网盘（{{ bindings.length }}）
      </h2>

      <div v-if="bindings.length > 0" class="space-y-2.5">
        <div
          v-for="b in bindings"
          :key="b.id"
          class="glass-well flex items-center justify-between gap-3 rounded-[16px] px-4 py-3.5"
        >
          <div class="min-w-0">
            <p class="truncate text-sm font-medium text-[#EEF0F5]">
              {{ b.driveLabel }} · {{ b.accountName }}
            </p>
            <p class="mt-0.5 text-xs text-[#4CC38A]">已启用个人网盘播放直链</p>
          </div>
          <button
            type="button"
            class="glass-pill-danger flex shrink-0 items-center gap-1 rounded-full px-3.5 py-1.5 text-xs font-medium"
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

    <!-- Floating Glass QR Scan Modal -->
    <Teleport to="body">
      <div
        v-if="activeQr"
        role="dialog"
        aria-modal="true"
        class="glass-modal-backdrop fixed inset-0 z-[85] flex items-center justify-center p-4 backdrop-blur-lg"
        @click.self="closeQrModal"
      >
        <div
          class="modal-surface glass-modal flex w-full max-w-md flex-col items-center rounded-[28px] p-6 text-center sm:p-7"
        >
          <div class="flex w-full items-center justify-between gap-3">
            <span class="text-[15px] font-semibold text-[#EEF0F5]">
              扫码绑定 · {{ labelForDrive(activeQr.driveType) }}
            </span>
            <button
              type="button"
              aria-label="关闭扫码窗口"
              class="glass-close-circle flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
              @click="closeQrModal"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <div class="mt-5 overflow-hidden rounded-[20px] border border-white/25 bg-white p-4 shadow-lg">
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
              class="glass-pill h-10 flex-1 rounded-full text-xs font-medium"
              @click="handleStartScan(activeQr.driveType)"
            >
              刷新二维码
            </button>
            <button
              type="button"
              class="gold-btn h-10 flex-1 rounded-full text-xs font-semibold"
              @click="closeQrModal"
            >
              完成 / 关闭
            </button>
          </div>
        </div>
      </div>
    </Teleport>

    <!-- Floating Glass Credential / Token Binding Modal -->
    <Teleport to="body">
      <div
        v-if="credentialModalDrive"
        role="dialog"
        aria-modal="true"
        class="glass-modal-backdrop fixed inset-0 z-[85] flex items-center justify-center p-4 backdrop-blur-lg"
        @click.self="closeCredentialModal"
      >
        <div
          class="modal-surface glass-modal flex max-h-[86dvh] w-full max-w-lg flex-col overflow-hidden rounded-[28px]"
        >
          <div class="flex items-center justify-between gap-3 border-b border-white/[0.08] px-6 py-4 sm:px-7 sm:py-5">
            <div class="flex items-center gap-3">
              <div
                class="flex h-9 w-9 shrink-0 items-center justify-center rounded-[12px] border border-[#E5B869]/30 bg-[#E5B869]/15 text-[#E5B869]"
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
              aria-label="关闭绑定窗口"
              class="glass-close-circle flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
              @click="closeCredentialModal"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <div class="flex-1 space-y-4 overflow-y-auto px-6 py-5 sm:px-7">
            <div class="flex items-start gap-2.5 rounded-[16px] border border-[#E5B869]/25 bg-[#E5B869]/[0.08] p-3.5">
              <ShieldCheck class="mt-0.5 h-4 w-4 shrink-0 text-[#E5B869]" />
              <p class="text-xs leading-relaxed text-[#D6DAE4]">
                {{ credentialModalDrive.credentialHelperTip }}
              </p>
            </div>

            <div>
              <label class="mb-1.5 block text-xs font-medium text-[#A0A7B7]">账号备注名称（选填）</label>
              <input
                v-model="credAccountName"
                type="text"
                placeholder="例如 我的主力盘（留空自动识别）"
                class="glass-input w-full rounded-[14px] px-4 py-2.5 text-sm"
              />
            </div>

            <div>
              <label class="mb-1.5 block text-xs font-medium text-[#A0A7B7]">
                {{ credentialModalDrive.credentialInputLabel }}
              </label>
              <div class="relative">
                <input
                  v-model="credPrimaryValue"
                  :type="showPrimarySecret ? 'text' : 'password'"
                  autocomplete="off"
                  spellcheck="false"
                  :placeholder="credentialModalDrive.credentialPlaceholder"
                  class="glass-input w-full rounded-[14px] py-2.5 pl-4 pr-11 text-sm"
                />
                <button
                  type="button"
                  class="absolute right-2.5 top-1/2 flex h-7 w-7 -translate-y-1/2 items-center justify-center rounded-full text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
                  :title="showPrimarySecret ? '隐藏内容' : '显示核对'"
                  @click="showPrimarySecret = !showPrimarySecret"
                >
                  <EyeOff v-if="showPrimarySecret" class="h-4 w-4" />
                  <Eye v-else class="h-4 w-4" />
                </button>
              </div>
            </div>

            <div v-if="credentialModalDrive.secondaryFieldLabel">
              <label class="mb-1.5 block text-xs font-medium text-[#A0A7B7]">
                {{ credentialModalDrive.secondaryFieldLabel }}
              </label>
              <div class="relative">
                <input
                  v-model="credSecondaryValue"
                  :type="showSecondarySecret ? 'text' : 'password'"
                  autocomplete="off"
                  spellcheck="false"
                  :placeholder="credentialModalDrive.secondaryFieldPlaceholder || ''"
                  class="glass-input w-full rounded-[14px] py-2.5 pl-4 pr-11 text-sm"
                />
                <button
                  type="button"
                  class="absolute right-2.5 top-1/2 flex h-7 w-7 -translate-y-1/2 items-center justify-center rounded-full text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
                  :title="showSecondarySecret ? '隐藏内容' : '显示核对'"
                  @click="showSecondarySecret = !showSecondarySecret"
                >
                  <EyeOff v-if="showSecondarySecret" class="h-4 w-4" />
                  <Eye v-else class="h-4 w-4" />
                </button>
              </div>
            </div>
          </div>

          <div class="flex items-center justify-end gap-2.5 border-t border-white/[0.08] px-6 py-4 sm:px-7">
            <button
              type="button"
              class="glass-pill h-10 rounded-full px-5 text-xs font-medium"
              :disabled="credSubmitting"
              @click="closeCredentialModal"
            >
              取消
            </button>
            <button
              type="button"
              class="gold-btn flex h-10 items-center gap-1.5 rounded-full px-6 text-xs font-semibold"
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

<style scoped>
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

.glass-card-bound {
  border-color: rgba(76, 195, 138, 0.36);
}

:global(html.light) .glass-card-bound {
  border-color: rgba(22, 163, 74, 0.36);
}

.glass-well {
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid rgba(255, 255, 255, 0.09);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.08);
}

:global(html.light) .glass-well {
  background: rgba(255, 255, 255, 0.58);
  border-color: rgba(28, 25, 23, 0.08);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.9),
    0 4px 14px -8px rgba(28, 25, 23, 0.08);
}

.glass-tag {
  background: rgba(255, 255, 255, 0.065);
  border: 1px solid rgba(255, 255, 255, 0.09);
}

:global(html.light) .glass-tag {
  background: rgba(255, 255, 255, 0.68);
  border-color: rgba(28, 25, 23, 0.09);
}

.glass-input {
  background: rgba(13, 16, 24, 0.56);
  border: 1px solid rgba(255, 255, 255, 0.11);
  color: #eef0f5;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.07);
  transition:
    border-color 150ms ease,
    box-shadow 150ms ease,
    background-color 150ms ease;
}

.glass-input::placeholder {
  color: #7a8296;
}

.glass-input:focus {
  outline: none;
  border-color: rgba(229, 184, 105, 0.62);
  box-shadow: 0 0 0 3px rgba(229, 184, 105, 0.15);
}

:global(html.light) .glass-input {
  background: rgba(255, 255, 255, 0.78);
  border-color: rgba(28, 25, 23, 0.12);
  color: #1c1917;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.94);
}

:global(html.light) .glass-input::placeholder {
  color: #9c958d;
}

:global(html.light) .glass-input:focus {
  border-color: rgba(200, 147, 58, 0.72);
  box-shadow: 0 0 0 3px rgba(200, 147, 58, 0.18);
}

.glass-pill,
.glass-close-circle {
  background: rgba(255, 255, 255, 0.07);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(255, 255, 255, 0.12);
  color: #d6dae4;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.13);
  transition:
    background-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    border-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 120ms cubic-bezier(0.22, 1, 0.36, 1);
}

.glass-pill:hover:not(:disabled),
.glass-close-circle:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.13);
  border-color: rgba(255, 255, 255, 0.22);
  color: #eef0f5;
}

.glass-pill:active:not(:disabled),
.glass-close-circle:active:not(:disabled) {
  transform: scale(0.97);
}

.glass-pill:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

:global(html.light) .glass-pill,
:global(html.light) .glass-close-circle {
  background: rgba(255, 255, 255, 0.72);
  border-color: rgba(28, 25, 23, 0.1);
  color: #292524;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 3px 10px -4px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-pill:hover:not(:disabled),
:global(html.light) .glass-close-circle:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.94);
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

.glass-pill-danger {
  background: rgba(229, 72, 77, 0.12);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(242, 132, 136, 0.32);
  color: #f4979a;
  box-shadow: inset 0 1px 0 rgba(255, 220, 220, 0.12);
  transition:
    background-color 150ms ease,
    border-color 150ms ease,
    transform 120ms ease;
}

.glass-pill-danger:hover {
  background: rgba(229, 72, 77, 0.2);
  border-color: rgba(242, 132, 136, 0.5);
}

:global(html.light) .glass-pill-danger {
  background: rgba(254, 242, 242, 0.8);
  border-color: rgba(220, 38, 38, 0.28);
  color: #b91c1c;
}

:global(html.light) .glass-pill-danger:hover {
  background: rgba(254, 226, 226, 0.95);
  border-color: rgba(220, 38, 38, 0.42);
}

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
</style>
