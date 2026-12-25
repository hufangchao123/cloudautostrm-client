<script setup lang="ts">
import { AlertCircle, CheckCircle2, Info, X } from 'lucide-vue-next';
import { dismissToast, toasts } from '@/stores/appState';
</script>

<template>
  <Teleport to="body">
    <div
      class="pointer-events-none fixed right-4 top-12 z-[100] flex w-[min(340px,calc(100vw-2rem))] flex-col gap-2"
    >
      <TransitionGroup name="toast">
        <div
          v-for="item in toasts"
          :key="item.id"
          class="toast-item pointer-events-auto flex items-start gap-2.5 rounded-[12px] border px-3.5 py-2.5 text-[13px] shadow-cinema backdrop-blur-xl"
          :class="{
            'toast-success border-[#4CC38A]/25 bg-[#111916]/95 text-[#D8F3E5]': item.kind === 'success',
            'toast-error border-[#E5484D]/30 bg-[#1D1215]/95 text-[#FAD4D6]': item.kind === 'error',
            'toast-info border-[#E5B869]/25 bg-[#181611]/95 text-[#F6E4C0]': item.kind === 'info',
          }"
        >
          <CheckCircle2 v-if="item.kind === 'success'" class="mt-0.5 h-4 w-4 shrink-0 text-[#4CC38A]" />
          <AlertCircle v-else-if="item.kind === 'error'" class="mt-0.5 h-4 w-4 shrink-0 text-[#E5484D]" />
          <Info v-else class="mt-0.5 h-4 w-4 shrink-0 text-[#E5B869]" />
          <span class="flex-1 leading-snug">{{ item.text }}</span>
          <button
            type="button"
            class="rounded-[6px] p-0.5 text-[#8C93A4] transition-colors hover:bg-white/10 hover:text-white"
            @click="dismissToast(item.id)"
          >
            <X class="h-3.5 w-3.5" />
          </button>
        </div>
      </TransitionGroup>
    </div>
  </Teleport>
</template>

<style scoped>
.toast-enter-active,
.toast-leave-active {
  transition: opacity 180ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 180ms cubic-bezier(0.22, 1, 0.36, 1);
}
.toast-enter-from,
.toast-leave-to {
  opacity: 0;
  transform: translateY(-6px);
}
</style>
