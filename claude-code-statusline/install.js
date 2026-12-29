#!/usr/bin/env node
/**
 * ccstatusline one-click installer / uninstaller.
 * Cross-platform: Windows / macOS / Linux — only requires Node.js (which
 * Claude Code itself depends on, so it is always present).
 *
 * Usage:
 *   node install.js                          install from a cloned repo (reads statusline.sh beside it)
 *   node install.js /path/to/statusline.sh   install from a local file
 *   curl -fsSL <url> | node                  remote install (downloads statusline.sh from GitHub)
 *   node install.js --uninstall              remove statusLine config and the installed script
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const https = require('https');
const { spawnSync } = require('child_process');

const REPO_RAW_BASE = 'https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline';

const IS_WINDOWS = process.platform === 'win32';

// Respect Claude Code's custom config dir when set.
const CLAUDE_DIR = process.env.CLAUDE_CONFIG_DIR
  ? path.resolve(process.env.CLAUDE_CONFIG_DIR)
  : path.join(os.homedir(), '.claude');
const TARGET = path.join(CLAUDE_DIR, 'statusline.sh');
const SETTINGS = path.join(CLAUDE_DIR, 'settings.json');

const USAGE = `用法：
  node install.js                          在仓库目录内安装（读取旁边的 statusline.sh）
  node install.js /path/to/statusline.sh   从本地文件安装
  node install.js --uninstall              卸载（移除 statusLine 配置并删除脚本）`;

// Colors: only when writing to a terminal (and NO_COLOR is unset), so
// piped output and log files stay free of ANSI escape codes.
const colorFor = (stream) =>
  (stream.isTTY && !process.env.NO_COLOR && process.env.TERM !== 'dumb')
    ? { green: '\x1b[32m', yellow: '\x1b[33m', red: '\x1b[31m', reset: '\x1b[0m' }
    : { green: '', yellow: '', red: '', reset: '' };
const OUT = colorFor(process.stdout);
const ERR = colorFor(process.stderr);

function ok(msg) { console.log(`${OUT.green}✓ ${msg}${OUT.reset}`); }
function warn(msg) { console.log(`${OUT.yellow}⚠ ${msg}${OUT.reset}`); }

// The Windows flow "curl.exe -o install.js && node install.js" is the only
// mode that leaves install.js on disk (curl | node piping never writes a
// file). Detect that lone downloaded copy — but never one inside a repo.
const DOWNLOADED_SELF = (() => {
  const self = process.argv[1];
  if (!self) return null; // piped via stdin
  const resolved = path.resolve(self);
  if (path.basename(resolved).toLowerCase() !== 'install.js') return null;
  // Compare real paths: argv[1] and cwd may differ by symlinks (/var vs
  // /private/var on macOS) even when they denote the same directory.
  let dir;
  try {
    dir = fs.realpathSync(path.dirname(resolved));
  } catch (e) {
    return null;
  }
  if (dir !== fs.realpathSync(process.cwd())) return null;
  if (fs.existsSync(path.join(dir, 'statusline.sh'))) return null; // repo clone
  if (fs.existsSync(path.join(dir, '.git'))) return null; // repo clone
  return resolved;
})();

// Remove the downloaded installer after a successful run. On failure it is
// deliberately kept so the user can fix the problem and re-run directly.
function cleanupDownloadedSelf() {
  if (DOWNLOADED_SELF && fs.existsSync(DOWNLOADED_SELF)) {
    try {
      fs.unlinkSync(DOWNLOADED_SELF);
      ok(`已清理下载的安装脚本：${DOWNLOADED_SELF}`);
    } catch (e) {
      console.log(`  （安装脚本可手动删除：${DOWNLOADED_SELF}）`);
    }
  }
}

function die(msg) {
  console.error(`${ERR.red}错误：${msg}${ERR.reset}`);
  if (DOWNLOADED_SELF && fs.existsSync(DOWNLOADED_SELF)) {
    console.error(`（安装脚本保留在 ${DOWNLOADED_SELF}，修复后可直接 node install.js 重试）`);
  }
  process.exit(1);
}

// ── Download (follows redirects, e.g. repo renames) ─────
function download(url, redirectsLeft) {
  redirectsLeft = redirectsLeft === undefined ? 5 : redirectsLeft;
  return new Promise((resolve, reject) => {
    https.get(url, { headers: { 'User-Agent': 'ccstatusline-installer' } }, (res) => {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
        res.resume();
        if (redirectsLeft <= 0) return reject(new Error('重定向次数过多'));
        return resolve(download(res.headers.location, redirectsLeft - 1));
      }
      if (res.statusCode !== 200) {
        res.resume();
        return reject(new Error(`下载失败：HTTP ${res.statusCode}（${url}）`));
      }
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve(Buffer.concat(chunks)));
    }).on('error', reject);
  });
}

// ── Locate bash ─────────────────────────────────────────
// Windows: prefer Git Bash's canonical locations first — `where bash` often
// returns C:\Windows\System32\bash.exe, which is the WSL launcher, not Git Bash.
function findBash() {
  if (IS_WINDOWS) {
    const candidates = [
      'C:/Program Files/Git/bin/bash.exe',
      'C:/Program Files (x86)/Git/bin/bash.exe',
    ];
    for (const c of candidates) {
      if (fs.existsSync(c)) return c;
    }
  }
  const which = spawnSync(IS_WINDOWS ? 'where' : 'which', ['bash'], { encoding: 'utf8' });
  if (which.status === 0) {
    for (const line of which.stdout.trim().split(/\r?\n/)) {
      const p = line.trim();
      if (!p) continue;
      if (IS_WINDOWS && /system32/i.test(p)) continue; // WSL launcher, skip
      return p;
    }
  }
  return null;
}

function toWinPath(p) {
  return p.replace(/\\/g, '/');
}

// ── statusLine command written into settings.json ───────
function buildCommand(bashPath) {
  if (IS_WINDOWS) {
    if (bashPath) return `"${toWinPath(bashPath)}" "${toWinPath(TARGET)}"`;
    warn('未找到 Git Bash（bash.exe），暂以裸 bash 命令写入。状态栏若不显示，请安装 Git for Windows 后重跑安装：');
    warn('  https://git-scm.com/download/win');
    return `bash "${toWinPath(TARGET)}"`;
  }
  return `bash "${TARGET}"`;
}

// ── Dependency checks (non-fatal except syntax errors) ──
function checkRuntime(bashPath) {
  if (!bashPath) {
    warn('未检测到 bash：statusline.sh 需要 bash 运行（macOS/Linux 系统自带；Windows 装 Git for Windows）');
    return;
  }
  const syntax = spawnSync(bashPath, ['-n', TARGET], { encoding: 'utf8' });
  if (syntax.status !== 0) {
    die('statusline.sh 语法检查失败：\n' + (syntax.stderr || '未知错误'));
  }
  const jq = spawnSync(bashPath, ['-c', 'command -v jq'], { encoding: 'utf8' });
  if (jq.status !== 0) {
    warn('未检测到 jq：statusline 运行需要 jq 解析 stdin JSON。安装命令：');
    warn(IS_WINDOWS ? '  winget install jqlang.jq' :
         process.platform === 'darwin' ? '  brew install jq' :
         '  sudo apt install jq   # 或 dnf install jq');
  }
}

// ── settings.json merge (preserves every other key) ─────
function readSettings() {
  let raw;
  try {
    raw = fs.readFileSync(SETTINGS, 'utf8');
  } catch (e) {
    if (e.code === 'ENOENT') return {};
    die(`无法读取 ${SETTINGS}：${e.message}`);
  }
  if (!raw.trim()) return {};
  try {
    const parsed = JSON.parse(raw);
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
      throw new Error('顶层不是 JSON 对象');
    }
    return parsed;
  } catch (e) {
    die(`${SETTINGS} 不是合法 JSON（${e.message}），已取消安装，原文件未改动。请先手动修复后重试。`);
  }
}

function backupSettings() {
  if (fs.existsSync(SETTINGS)) {
    fs.copyFileSync(SETTINGS, SETTINGS + '.bak');
  }
}

// Write settings.json only when the serialized content differs from what is
// on disk. Repeated installs then become true no-ops, and settings.json.bak
// always keeps the genuine pre-install state instead of being refreshed.
// Returns whether anything was written.
function writeSettingsIfChanged(settings) {
  const next = JSON.stringify(settings, null, 2) + '\n';
  let current = null;
  try {
    current = fs.readFileSync(SETTINGS, 'utf8');
  } catch (e) { /* file absent */ }
  if (current === next) {
    ok(`配置已是最新，未改动：${SETTINGS}`);
    return false;
  }
  backupSettings();
  fs.writeFileSync(SETTINGS, next, 'utf8');
  ok(`已写入配置：${SETTINGS}`);
  return true;
}

// ── Install ─────────────────────────────────────────────
async function resolveSource(explicitPath) {
  if (explicitPath) {
    const p = path.resolve(explicitPath);
    if (!fs.existsSync(p)) die(`找不到文件：${p}`);
    ok(`使用本地源文件：${p}`);
    return fs.readFileSync(p);
  }
  // Prefer statusline.sh beside this installer so `node claude-code-statusline/install.js`
  // works from the monorepo root; fall back to the current directory.
  const local = [
    path.resolve(__dirname, 'statusline.sh'),
    path.resolve(process.cwd(), 'statusline.sh'),
  ].find((p) => fs.existsSync(p));
  if (local) {
    ok(`使用本地源文件：${local}`);
    return fs.readFileSync(local);
  }
  console.log('正在从 GitHub 下载 statusline.sh …');
  try {
    return await download(`${REPO_RAW_BASE}/statusline.sh`);
  } catch (e) {
    die(`${e.message}\n网络不通时可手动下载 statusline.sh，再执行：node install.js /path/to/statusline.sh`);
  }
}

async function install(explicitPath) {
  // Validate settings.json BEFORE touching anything, so a broken file
  // aborts the install with zero side effects.
  const settings = readSettings();
  const source = await resolveSource(explicitPath);
  const bashPath = findBash();

  fs.mkdirSync(CLAUDE_DIR, { recursive: true });

  // Only rewrite the script when its content differs; a re-install must not
  // silently discard local edits (e.g. API_FALLBACK_ENABLED=true).
  const installed = fs.existsSync(TARGET) ? fs.readFileSync(TARGET) : null;
  const sameScript = installed !== null && installed.equals(source);
  if (installed !== null && !sameScript) {
    warn('已存在的 statusline.sh 与安装源不同，将覆盖——本地修改（如 API_FALLBACK_ENABLED）会丢失');
  }
  let changed = false;
  if (sameScript) {
    ok(`脚本已是最新：${TARGET}`);
  } else {
    fs.writeFileSync(TARGET, source);
    ok(`已安装脚本：${TARGET}`);
    changed = true;
  }
  try { fs.chmodSync(TARGET, 0o755); } catch (e) { /* Windows: no-op */ }

  checkRuntime(bashPath);

  const command = buildCommand(bashPath);
  const existing = settings.statusLine && settings.statusLine.command;
  if (existing && existing !== command) {
    warn('检测到已有的 statusLine 配置，将覆盖（改动前会备份为 settings.json.bak）');
  }
  settings.statusLine = { type: 'command', command };
  const configChanged = writeSettingsIfChanged(settings);
  if (configChanged) {
    console.log('  statusLine 命令：' + command);
  }
  changed = configChanged || changed;

  // Tailor the closing line so a no-op run doesn't read as if something
  // had been modified.
  console.log('');
  if (changed) {
    console.log(`${OUT.green}安装完成。重启 Claude Code（或在会话中运行 /statusline）即可生效。${OUT.reset}`);
  } else {
    console.log(`${OUT.green}已是最新，未做任何改动。${OUT.reset}`);
  }
  cleanupDownloadedSelf();
}

// ── Uninstall ───────────────────────────────────────────
function uninstall() {
  if (fs.existsSync(SETTINGS)) {
    const settings = readSettings();
    if ('statusLine' in settings) {
      backupSettings();
      delete settings.statusLine;
      fs.writeFileSync(SETTINGS, JSON.stringify(settings, null, 2) + '\n', 'utf8');
      ok(`已移除 ${SETTINGS} 中的 statusLine 配置`);
    } else {
      console.log('settings.json 中没有 statusLine 配置，跳过。');
    }
  } else {
    console.log(`未找到 ${SETTINGS}，跳过。`);
  }
  if (fs.existsSync(TARGET)) {
    fs.rmSync(TARGET);
    ok(`已删除 ${TARGET}`);
  } else {
    console.log(`未找到 ${TARGET}，跳过。`);
  }
  console.log(`${OUT.green}卸载完成。重启 Claude Code 后状态栏恢复默认。${OUT.reset}`);
  cleanupDownloadedSelf();
}

// ── Main ────────────────────────────────────────────────
async function main() {
  const args = process.argv.slice(2);
  if (args.includes('-h') || args.includes('--help')) {
    console.log(USAGE);
    return;
  }
  if (args.includes('--uninstall') || args.includes('-u')) {
    uninstall();
    return;
  }
  await install(args.find((a) => !a.startsWith('-')));
}

main().catch((e) => die(e.message));
