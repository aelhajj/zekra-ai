import type { Config } from "tailwindcss";

const config: Config = {
  content: ["./app/**/*.{ts,tsx}", "./components/**/*.{ts,tsx}"],
  theme: {
    extend: {
      colors: {
        ink: {
          950: "#1a1228",
          900: "#221636",
          800: "#2c1d44",
          700: "#392554",
        },
        zekra: {
          // Mirrors flutter/lib/ui/shared/theme.dart — soft lavender/violet.
          50:  "#f5f0fb",
          100: "#ebe0f7",
          200: "#d4c0ee",
          300: "#b89adf",
          400: "#9a73d0",
          500: "#7c4dc1",
          600: "#6938b0",
          700: "#532b8e",
          800: "#3e2168",
          900: "#2a1746",
        },
        cream: "#fbf7f1",
        warm: "#f4ead8",
      },
      fontFamily: {
        display: ["'Instrument Serif'", "Georgia", "serif"],
        body: ["'DM Sans'", "-apple-system", "BlinkMacSystemFont", "sans-serif"],
      },
      keyframes: {
        float: {
          "0%,100%": { transform: "translateY(0px)" },
          "50%": { transform: "translateY(-12px)" },
        },
        shimmer: {
          "0%": { backgroundPosition: "-200% 0" },
          "100%": { backgroundPosition: "200% 0" },
        },
        gradient: {
          "0%,100%": { backgroundPosition: "0% 50%" },
          "50%": { backgroundPosition: "100% 50%" },
        },
        glow: {
          "0%,100%": { opacity: "0.6" },
          "50%": { opacity: "1" },
        },
      },
      animation: {
        float: "float 6s ease-in-out infinite",
        shimmer: "shimmer 3s linear infinite",
        gradient: "gradient 12s ease infinite",
        glow: "glow 4s ease-in-out infinite",
      },
    },
  },
  plugins: [],
};
export default config;
