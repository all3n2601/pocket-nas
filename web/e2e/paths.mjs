import path from "node:path";
import { fileURLToPath } from "node:url";

export const webRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
export const workRoot = path.join(webRoot, "test-results", "e2e-work");
export const serverBin = path.resolve(webRoot, "..", "server", "target", "debug", "pocket-nas-server");

export const instances = {
  flowDesktop: { port: 8799 },
  flowPhone: { port: 8797 },
  shared: { port: 8798 },
  safety: { port: 8795 },
  stream: { port: 8794 },
  search: { port: 8792 },
  tidy: { port: 8791 },
  space: { port: 8793 },
  sample: { port: 8790 },
  csp: { port: 8789 },
};

export function dirsFor(name) {
  return { data: path.join(workRoot, name, "data"), share: path.join(workRoot, name, "media") };
}

export const sharedAuthFile = path.join(workRoot, "shared-auth.json");
export const CREDS = { username: "ada", password: "correct horse battery" };
