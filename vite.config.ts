import { defineConfig } from 'vite';
import vue from '@vitejs/plugin-vue';
import path from 'node:path';

export default defineConfig({
  base: './',
  plugins: [vue()],
  resolve: {
    alias: {
      '@': path.resolve(__dirname, 'src'),
    },
  },
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    target: 'es2020',
    rollupOptions: {
      output: {
        manualChunks: {
          hls: ['hls.js'],
          icons: ['lucide-vue-next'],
          vue: ['vue'],
        },
      },
    },
  },
  server: {
    port: 5173,
    strictPort: true,
  },
});
