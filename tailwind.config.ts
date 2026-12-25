import type { Config } from 'tailwindcss';

const config: Config = {
  content: ['./index.html', './src/**/*.{vue,js,ts,jsx,tsx}'],
  theme: {
    extend: {
      colors: {
        obsidian: {
          950: '#0B0C10',
          900: '#101218',
          850: '#13161D',
          800: '#181C26',
          700: '#222836',
          600: '#2F3647',
        },
        gold: {
          300: '#F3D396',
          400: '#E5B869',
          500: '#D4A14B',
          600: '#B88432',
        },
      },
      fontFamily: {
        sans: [
          'Inter',
          '"PingFang SC"',
          '"Hiragino Sans GB"',
          '"Microsoft YaHei UI"',
          '"Microsoft YaHei"',
          'system-ui',
          '-apple-system',
          'sans-serif',
        ],
      },
      boxShadow: {
        cinema: '0 24px 64px -16px rgba(0, 0, 0, 0.72)',
        goldGlow: '0 0 28px -6px rgba(229, 184, 105, 0.35)',
      },
    },
  },
  plugins: [],
};

export default config;
