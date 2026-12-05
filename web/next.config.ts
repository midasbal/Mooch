import type { NextConfig } from "next";

// Static export only. No server functions, no rewrites, no image optimization.
// Response headers live in vercel.json because next.config headers are not applied to a static export.
const config: NextConfig = {
  output: "export",
  trailingSlash: true,
  images: { unoptimized: true },
  reactStrictMode: true,
};

export default config;
