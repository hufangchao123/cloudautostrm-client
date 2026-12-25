<script setup lang="ts">
import { Keyboard, Smartphone, X } from 'lucide-vue-next';

defineProps<{
  open: boolean;
}>();

const emit = defineEmits<{
  (e: 'close'): void;
}>();

const keyboardShortcuts: Array<{ keys: string[]; desc: string }> = [
  { keys: ['Space'], desc: '播放 / 暂停' },
  { keys: ['←', '→'], desc: '快退 / 快进 10 秒' },
  { keys: ['Shift', '← / →'], desc: '快退 / 快进 30 秒' },
  { keys: ['↑', '↓'], desc: '增大 / 减小音量' },
  { keys: ['M'], desc: '静音 / 取消静音' },
  { keys: ['F'], desc: '进入 / 退出全屏' },
  { keys: ['C'], desc: '开启 / 关闭字幕' },
  { keys: ['I'], desc: '查看 / 隐藏播放参数' },
  { keys: ['S'], desc: '一键跳过片头 / 片尾' },
  { keys: ['N', 'P'], desc: '切换下一集 / 上一集' },
  { keys: ['?', 'H'], desc: '打开 / 关闭本帮助窗口' },
  { keys: ['Esc'], desc: '关闭弹窗 / 退出全屏 / 返回' },
];

const touchGestures: Array<{ title: string; desc: string }> = [
  { title: '画面左侧上下滑动', desc: '顺滑调节画面亮度（25% – 100%）' },
  { title: '画面右侧上下滑动', desc: '顺滑调节播放音量（0% – 100%）' },
  { title: '画面横向左右滑动', desc: '预览跳转时间点，松手后生效' },
  { title: '长按视频画面', desc: '临时以 2.0 倍速播放，松手恢复原速' },
  { title: '双击画面左 / 中 / 右', desc: '快退 10 秒 / 切换全屏 / 快进 10 秒' },
  { title: '直接拖入字幕文件', desc: '将本地 .srt / .vtt / .ass 拖进窗口即可挂载' },
];
</script>

<template>
  <Teleport to="body">
    <transition
      enter-active-class="transition duration-150 ease-out"
      enter-from-class="opacity-0"
      enter-to-class="opacity-100"
      leave-active-class="transition duration-150 ease-in"
      leave-from-class="opacity-100"
      leave-to-class="opacity-0"
    >
      <div
        v-if="open"
        data-cinema-dark="true"
        class="fixed inset-0 z-[96] flex items-center justify-center bg-black/75 p-4 backdrop-blur-md"
        @click.self="emit('close')"
      >
        <div
          class="modal-surface flex max-h-[86dvh] w-full max-w-2xl flex-col overflow-hidden rounded-[24px] border border-white/[0.1] bg-[#0F1219]/96 text-[#EEF0F5] shadow-2xl sm:rounded-[28px]"
          @click.stop
        >
          <!-- Header -->
          <div class="flex items-center justify-between border-b border-white/[0.08] px-5 py-4 sm:px-6">
            <div class="flex items-center gap-2.5">
              <div
                class="grid h-9 w-9 place-items-center rounded-xl border border-[#E5B869]/30 bg-[#E5B869]/12 text-[#E5B869]"
              >
                <Keyboard class="h-4 w-4" />
              </div>
              <div>
                <h3 class="text-[15px] font-semibold text-[#EEF0F5]">快捷键与手势操作说明</h3>
                <p class="mt-0.5 text-xs text-[#8C93A4]">
                  支持桌面端键盘控制与移动端触控手势
                </p>
              </div>
            </div>

            <button
              type="button"
              class="grid h-8 w-8 place-items-center rounded-full bg-white/[0.08] text-[#B6BDCC] transition hover:bg-white/[0.15] hover:text-white"
              title="关闭 (Esc)"
              @click="emit('close')"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <!-- Content -->
          <div class="grid flex-1 gap-5 overflow-y-auto px-5 py-5 sm:px-6 md:grid-cols-2">
            <!-- Keyboard Shortcuts -->
            <section class="space-y-2.5">
              <div class="flex items-center gap-1.5 text-xs font-semibold text-[#F3D396]">
                <Keyboard class="h-3.5 w-3.5 text-[#E5B869]" />
                <span>键盘快捷键</span>
              </div>
              <div class="space-y-1.5">
                <div
                  v-for="item in keyboardShortcuts"
                  :key="item.desc"
                  class="flex items-center justify-between gap-2 rounded-xl border border-white/[0.06] bg-white/[0.03] px-3 py-2 text-xs"
                >
                  <span class="text-[#D6DAE4]">{{ item.desc }}</span>
                  <div class="flex shrink-0 items-center gap-1">
                    <kbd
                      v-for="k in item.keys"
                      :key="k"
                      class="rounded-md border border-white/[0.14] bg-[#181C26] px-1.5 py-0.5 font-mono text-[11px] font-medium text-[#F3D396] shadow-sm"
                    >
                      {{ k }}
                    </kbd>
                  </div>
                </div>
              </div>
            </section>

            <!-- Touch & Mouse Gestures -->
            <section class="space-y-2.5">
              <div class="flex items-center gap-1.5 text-xs font-semibold text-[#F3D396]">
                <Smartphone class="h-3.5 w-3.5 text-[#E5B869]" />
                <span>触控手势与拖放操作</span>
              </div>
              <div class="space-y-2">
                <div
                  v-for="gesture in touchGestures"
                  :key="gesture.title"
                  class="rounded-xl border border-white/[0.06] bg-white/[0.03] px-3.5 py-2.5"
                >
                  <p class="text-xs font-medium text-[#EEF0F5]">{{ gesture.title }}</p>
                  <p class="mt-0.5 text-[11px] leading-relaxed text-[#8C93A4]">
                    {{ gesture.desc }}
                  </p>
                </div>
              </div>
            </section>
          </div>

          <!-- Footer -->
          <div class="flex items-center justify-between border-t border-white/[0.08] px-5 py-3.5 sm:px-6">
            <span class="text-[11px] text-[#7E8597]">
              在输入框打字时快捷键会自动暂停，避免误触
            </span>
            <button
              type="button"
              class="gold-btn rounded-xl px-4 py-1.5 text-xs"
              @click="emit('close')"
            >
              知道了
            </button>
          </div>
        </div>
      </div>
    </transition>
  </Teleport>
</template>
