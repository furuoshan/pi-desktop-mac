// The desktop /trust command must also work before a draft starts a Pi process.
// Use the managed Pi SDK's own trust store (including its cross-process lock).
import { readFileSync, realpathSync } from 'node:fs';
import { dirname, join, isAbsolute, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

try {
  const [installDir, folder, action, expected] = process.argv.slice(2);
  if (!isAbsolute(installDir) || !isAbsolute(folder)) throw new Error('无效的 Pi 安装或项目路径');
  const version = readFileSync(join(installDir, 'current-version'), 'utf8').trim();
  if (!/^[0-9A-Za-z._+-]+$/.test(version) || version === '.' || version === '..') {
    throw new Error('无效的 Pi 版本');
  }
  const sdk = join(installDir, 'releases', version, 'node_modules/@earendil-works/pi-coding-agent/dist/index.js');
  const { ProjectTrustStore, getAgentDir } = await import(pathToFileURL(sdk).href);
  const store = new ProjectTrustStore(getAgentDir());
  let cwd = resolve(folder);
  try { cwd = realpathSync(cwd); } catch { /* Same fallback as Pi for a path that does not exist yet. */ }
  const parent = dirname(cwd) === cwd ? null : dirname(cwd);
  let saved;
  if (action === 'read') {
    saved = store.getEntry(cwd);
  } else {
    if (cwd !== expected) throw new Error('项目目录已变化，请重新执行 /trust');
    if (action === 'parent' && parent !== null) {
      store.setMany([{ path: parent, decision: true }, { path: cwd, decision: null }]);
      saved = { path: parent, decision: true };
    } else if (action === 'trust' || action === 'deny') {
      const decision = action === 'trust';
      store.set(cwd, decision);
      saved = { path: cwd, decision };
    } else {
      throw new Error('无效的信任选项');
    }
  }
  process.stdout.write(JSON.stringify({ cwd, parent, saved }));
} catch (error) {
  console.error(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
}
