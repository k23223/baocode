// Build the Relay edition from the checked-in bilingual website, offline.
import { cpSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

function loginLink(zh) {
  return `<a class="pill-outline" href="https://www.mxouai.com/login" target="_top">${zh ? '登录' : 'Log in'}</a>`;
}

function homepage(html, zh) {
  const copy = zh ? {
    heroPill: '支持 macOS、Windows 和 Linux',
    heroH1a: '1元中转',
    heroH1b: '跨平台 AI 编程助手',
    heroSub: '用自然语言描述需求，让 AI 帮你写代码、改代码。在客户端就能充值积分、查看用量。离开电脑后，还能用手机远程查看桌面，继续和 AI 对话、修改代码。',
  } : {
    heroPill: 'For macOS, Windows and Linux',
    heroH1a: '1元中转',
    heroH1b: 'Your AI coding assistant',
    heroSub: 'Describe what you need in plain language and let AI write and edit code. Top up credits and check usage in the app. Away from your desk? View your desktop, chat with AI and edit code from your phone.',
  };
  const login = loginLink(zh);
  if (zh) html = html.replace('data-i18n="heroDlTitle">下载 1元中转<', 'data-i18n="heroDlTitle">下载 1元中转编程助手<');
  return html
    .replace(/<title>.*?<\/title>/, `<title>${copy.heroH1a} — ${copy.heroH1b}</title>`)
    .replace(/<meta name="description"[^>]*>/, `<meta name="description" content="${copy.heroSub}" />`)
    .replace(/(data-i18n="(heroPill|heroH1a|heroH1b|heroSub)"[^>]*>)[^<]*/g, (_, tag, key) => tag + copy[key])
    .replace('<a class="pill-white" id="hdrDl"', `${login}\n        $&`);
}

function page(html, stars) {
  return html
    .replace(/<a class="top-banner"[^>]*>[\s\S]*?<\/a>/g, '')
    .replace(/<a [^>]*href="\/(?:zh\/)?sponsor"[^>]*>.*?<\/a>/g, '')
    .replace(/<section id="reviews">[\s\S]*?<\/section>/g, '')
    .replace(/<dialog class="(?:say|star)"[^>]*>[\s\S]*?<\/dialog>/g, '')
    .replace(/<symbol id="ic-github".*?<\/symbol>/g, '')
    .replace(/<a [^>]*href="https:\/\/github\.com\/baocode-dev\/baocode"[^>]*>[\s\S]*?<\/a>/g, '')
    .replace(/<a [^>]*href="https:\/\/github\.com\/[^" ]+"[^>]*>(.*?)<\/a>/g, '$1')
    .replace(/<p>[^\n]*GitHub Actions[^\n]*<\/p>/g, '')
    .replace(/<li>[^\n]*(?:GitHub[^\n]*Star|star BaoCode on GitHub)[^\n]*<\/li>/gi, '')
    .replace(/<p>[^\n]*GitHub (?:and |与 )SignPath[^\n]*<\/p>/g, '')
    .replace(/\n5\. (?:Once it checks out|验证通过后)[\s\S]*?(?=<\/code>)/, '')
    .replace(/<h2>(?:通知 BaoCode 收录|Let BaoCode know)[\s\S]*?(?=<h2>(?:自己动手|By hand:))/, '')
    .replaceAll('https://github.com/me/app/actions', 'https://example.com/builds')
    .replace(/GitHub Enterprise (?:and |和)/g, '')
    .replaceAll('<code>baocode</code>', '<code>mxouai-relay</code>')
    .replace(/GitHub(?: \/ | or | 或 |、)GitLab/g, 'GitLab')
    .replace(/<script src="\/home\/([^"/]+)"><\/script>/g, (tag, file) => stars.has(file) ? '' : tag)
    .replace(/<svg class="brand-mark".*?<\/svg>/g, '<img src="/icon.png" width="32" height="32" alt="">')
    .replaceAll('BaoCode-*.deb', 'MxouaiRelay-*.deb')
    .replaceAll('BAOCODE</span>', '1元中转</span>')
    .replaceAll('BaoCode', '1元中转');
}

export function buildRelay(site, dist) {
  const stars = new Set();
  const read = file => readFileSync(join(site, file), 'utf8');
  const emit = (file, content) => writeFileSync(join(dist, file), content);
  mkdirSync(join(dist, 'home'), { recursive: true });
  for (const file of readdirSync(join(site, 'home'))) {
    if (!file.endsWith('.js')) continue;
    const js = read(`home/${file}`);
    if (js.includes('api.github.com/repos/')) {
      stars.add(file);
      continue;
    }
    emit(`home/${file}`, js.replace(/\/\* What users say[\s\S]*?renderVoices\(\);/, ''));
  }
  // Preserve URLs, protocol names and storage keys used by the client.
  for (const dir of ['', 'zh']) {
    mkdirSync(join(dist, dir), { recursive: true });
    for (const file of readdirSync(join(site, dir))) {
      if (!file.endsWith('.html') || file === 'sponsor.html') continue;
      const path = join(dir, file);
      const html = page(read(path), stars);
      const zh = dir === 'zh';
      emit(path, file === 'index.html' ? homepage(html, zh) : html.replace(
        /(<header class="top">[\s\S]*?)<\/header>/, `$1  ${loginLink(zh)}\n</header>`));
    }
  }
  for (const file of ['assets', 'qr', 'sounds', 'featured', 'channels', 'channels.json', 'codex.json', 'brand',
    '_headers', '_redirects', 'head.js', 'import.js', 'activate.js', 'flutter-window.css']) {
    cpSync(join(site, file), join(dist, file), { recursive: true });
  }
  for (const file of readdirSync(join(site, 'home')).filter(f => f.endsWith('.css'))) {
    cpSync(join(site, 'home', file), join(dist, 'home', file));
  }
  emit('style.css', read('style.css') + `
.top .brand::before { content: none; }
.top .brand img { display: block; width: 32px; height: 32px; }
.top .pill-outline { order: 1; height: 34px; padding: 0 13px; border: 1px solid var(--rule-hi); border-radius: 999px; }
.top .pill-outline:hover { border-color: var(--rule-hover); }
@media (max-width: 650px) {
  .top { gap: 6px; padding: 0 10px; }
  .top a[href*="changelog"]:not(.lang) { display: none; }
  .top .lang, .top .pill-outline, .top a[href$="/download"]:not(.lang) { padding: 0 8px; }
}
@media (max-width: 380px) {
  .top .brand { font-size: 0; gap: 0; }
}
`);
  const logo = join(site, '..', 'assets', 'branding', 'relay_app_icon.png');
  cpSync(logo, join(dist, 'icon.png'));
  emit('site.js', read('site.js').replaceAll('BaoCode', '1元中转'));
  emit('download.js', read('download.js').split('// A download clicked:')[0]);
  emit('flutter-window.js', read('flutter-window.js').replaceAll('BaoCode', '1元中转')
    .replaceAll('<span>baocode</span>', '<span>1元中转</span>')
    .replaceAll('/assets/app_icon.png', '/icon.png').replaceAll('simple-icons:github', 'lucide:git-branch')
    .replaceAll('Draft the GitHub release', 'Draft the release'));
}
