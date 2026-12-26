import { defineConfig } from "@playwright/test";
import { dirsFor, instances, serverBin, sharedAuthFile } from "./e2e/paths.mjs";

const url = (port: number) => `http://127.0.0.1:${port}`;

// The launch intro would sit over the page for ~1.8 s and swallow clicks; e2e runs with it switched off.
const introOff = (port: number) => ({
  cookies: [],
  origins: [{ origin: url(port), localStorage: [{ name: "pocket-nas-intro", value: "off" }] }],
});

function server(name: keyof typeof instances) {
  const { port } = instances[name];
  return {
    command: serverBin,
    url: `${url(port)}/api/v1/setup/status`,
    reuseExistingServer: false,
    timeout: 60_000,
    env: { POCKET_NAS_BIND: `127.0.0.1:${port}`, POCKET_NAS_DATA_DIR: dirsFor(name).data, POCKET_NAS_TRAY: "0" },
  };
}

export default defineConfig({
  testDir: "e2e",
  testMatch: /.*\.spec\.ts/,
  fullyParallel: false,
  workers: 1,
  // One retry on CI only, so a rare timing slip does not fail the job. Locally a failure stays a failure.
  retries: process.env.CI ? 1 : 0,
  reporter: [["list"]],
  outputDir: "test-results/pw",
  globalSetup: "./e2e/global-setup.ts",
  webServer: [server("flowDesktop"), server("flowPhone"), server("shared"), server("safety"), server("stream"), server("search"), server("tidy"), server("sample"), server("csp"), server("space")],
  use: { trace: "retain-on-failure" },
  projects: [
    {
      name: "flow-desktop",
      testMatch: /flow\.spec\.ts/,
      use: { baseURL: url(instances.flowDesktop.port), storageState: introOff(instances.flowDesktop.port), viewport: { width: 1280, height: 800 }, colorScheme: "light" },
    },
    {
      name: "flow-phone",
      testMatch: /flow\.spec\.ts/,
      use: { baseURL: url(instances.flowPhone.port), storageState: introOff(instances.flowPhone.port), viewport: { width: 390, height: 844 }, colorScheme: "dark" },
    },
    {
      name: "safety",
      testMatch: /safety\.spec\.ts/,
      use: { baseURL: url(instances.safety.port), storageState: introOff(instances.safety.port), viewport: { width: 1280, height: 800 }, colorScheme: "light" },
    },
    {
      name: "stream",
      testMatch: /stream\.spec\.ts/,
      use: { baseURL: url(instances.stream.port), storageState: introOff(instances.stream.port), viewport: { width: 1280, height: 800 }, colorScheme: "light" },
    },
    {
      name: "search",
      testMatch: /search\.spec\.ts/,
      use: { baseURL: url(instances.search.port), storageState: introOff(instances.search.port), viewport: { width: 1280, height: 800 }, colorScheme: "light" },
    },
    {
      name: "tidy",
      testMatch: /housekeeping\.spec\.ts/,
      use: { baseURL: url(instances.tidy.port), storageState: introOff(instances.tidy.port), viewport: { width: 1280, height: 900 }, colorScheme: "light" },
    },
    {
      name: "sample",
      testMatch: /sample\.spec\.ts/,
      use: { baseURL: url(instances.sample.port), storageState: introOff(instances.sample.port), viewport: { width: 1280, height: 900 }, colorScheme: "light" },
    },
    {
      name: "csp",
      testMatch: /csp\.spec\.ts/,
      use: { baseURL: url(instances.csp.port), storageState: introOff(instances.csp.port), viewport: { width: 1280, height: 900 }, colorScheme: "light" },
    },
    {
      name: "space",
      testMatch: /space\.spec\.ts/,
      use: { baseURL: url(instances.space.port), storageState: introOff(instances.space.port), viewport: { width: 1280, height: 900 }, colorScheme: "light" },
    },
    {
      name: "responsive-light",
      testMatch: /responsive\.spec\.ts/,
      use: { baseURL: url(instances.shared.port), colorScheme: "light", storageState: sharedAuthFile },
    },
    {
      name: "responsive-dark",
      testMatch: /responsive\.spec\.ts/,
      use: { baseURL: url(instances.shared.port), colorScheme: "dark", storageState: sharedAuthFile },
    },
    {
      name: "motion",
      testMatch: /motion\.spec\.ts/,
      use: { baseURL: url(instances.shared.port), viewport: { width: 1280, height: 800 }, colorScheme: "light", storageState: sharedAuthFile },
    },
  ],
});
