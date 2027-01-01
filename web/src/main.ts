import './style.css';
import { credential, decrypt, encrypt, request, TOKEN_RE, validEndpoint, type Item, type Operation } from './protocol';

const app = document.querySelector<HTMLDivElement>('#app')!;
const DEFAULT_API = 'https://106.54.229.16/clipboard-sync';
type Space = { token: string; endpoint: string; items: Item[]; pending: Operation[] };
const activeKey = 'xclipboard.active.v1';
const cacheKey = (token: string) => `xclipboard.space.v1.${token}`;
let space: Space | null = null;
let busy = false;
let message = '';
let online = false;
let composer = '';
let configuring = false;
let renderVersion = 0;
const escapeHtml = (s: string) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;');
const uuid = () => crypto.randomUUID();
function persist() { if (!space) return; localStorage.setItem(cacheKey(space.token), JSON.stringify(space)); localStorage.setItem(activeKey, space.token); }
function openStored(token: string): Space | null { try { const s = JSON.parse(localStorage.getItem(cacheKey(token)) || 'null'); return s?.token === token && Array.isArray(s.items) && Array.isArray(s.pending) ? s : null; } catch { return null; } }
function displayItems(s: Space) {
  let items = [...s.items];
  for (const op of s.pending) {
    if (op.action === 'add') items = [{ id: op.id!, data: op.data!, createdAt: op.createdAt! }, ...items.filter(i => i.id !== op.id)];
    else if (op.action === 'delete') items = items.filter(i => i.id !== op.id);
    else items = [];
    items = items.slice(0, 20);
  }
  return items;
}
async function sync() {
  if (!space || busy) return;
  const current = space; busy = true;
  const before = JSON.stringify([current.items, current.pending, online, message]);
  try {
    while (current.pending.length) {
      const op = current.pending[0];
      const { createdAt: _createdAt, ...body } = op;
      await request(current.endpoint, current.token, body);
      current.items = displayItems({ ...current, pending: [op] });
      current.pending.shift();
      if (space !== current) break;
      persist();
    }
    if (space !== current) return;
    const result = await request(current.endpoint, current.token, { action: 'pull' });
    if (space !== current) return;
    if (!Array.isArray(result.items)) throw new Error('服务器返回的数据无效');
    current.items = result.items; online = true; message = ''; persist();
  } catch (error) { if (space === current) { online = false; message = error instanceof Error ? error.message : '暂时无法连接'; } }
  finally { busy = false; if (space === current && before !== JSON.stringify([current.items, current.pending, online, message])) void render(); }
}
async function connect(token: string, endpoint: string) {
  token = token.trim();
  if (!TOKEN_RE.test(token)) throw new Error('令牌格式不正确');
  endpoint = validEndpoint(endpoint.trim());
  await credential(token);
  await request(endpoint, token, { action: 'pull' });
  const old = openStored(token);
  space = old ? { ...old, endpoint } : { token, endpoint, items: [], pending: [] };
  configuring = false; online = true; message = ''; persist(); await sync();
}
async function render() {
  const version = ++renderVersion;
  const current = space;
  if (!current || configuring) {
    app.innerHTML = `<main class="shell connect"><div class="brand-icon">▤</div><p class="eyebrow">X CLIPBOARD</p><h1>把文字，放在一起。</h1><p class="intro">在 Mac 菜单栏生成令牌或二维码，连接你的共享剪贴板。</p><form id="connect-form" class="card form"><label for="token">空间令牌</label><input id="token" required autocomplete="off" spellcheck="false" placeholder="粘贴 Mac 上的令牌" value="${escapeHtml(current?.token ?? '')}"><label for="endpoint">同步接口</label><input id="endpoint" type="url" required autocomplete="url" value="${escapeHtml(current?.endpoint ?? DEFAULT_API)}"><button class="primary" type="submit">连接空间 <span>→</span></button><p class="hint">令牌可解密空间内容，请只分享给自己的设备。</p>${message ? `<p class="error">${escapeHtml(message)}</p>` : ''}${current ? '<button class="quiet" type="button" id="back">返回剪贴板</button>' : ''}</form><p class="foot">端到端加密 · 最多保留 20 条</p></main>`;
    document.querySelector<HTMLFormElement>('#connect-form')!.onsubmit = async event => {
      event.preventDefault(); const form = event.currentTarget as HTMLFormElement; const button = form.querySelector<HTMLButtonElement>('button[type=submit]')!; button.disabled = true; button.textContent = '正在连接…';
      try { await connect((document.querySelector<HTMLInputElement>('#token')!).value, (document.querySelector<HTMLInputElement>('#endpoint')!).value); }
      catch (error) { message = error instanceof Error ? error.message : '连接失败'; await render(); }
    };
    document.querySelector('#back')?.addEventListener('click', () => { configuring = false; message = ''; void render(); });
    return;
  }
  const items = displayItems(current);
  const decoded = await Promise.all(items.map(async item => { try { return { ...item, text: await decrypt(current.token, item.data) }; } catch { return { ...item, text: '无法解密这条内容' }; } }));
  if (space !== current || configuring || version !== renderVersion) return;
  const active = document.activeElement instanceof HTMLTextAreaElement && document.activeElement.id === 'text' ? document.activeElement : null;
  const selection = active ? [active.selectionStart, active.selectionEnd] : null;
  app.innerHTML = `<main class="shell"><header><div><p class="eyebrow">X CLIPBOARD</p><h1>剪贴板<span class="count">${decoded.length}</span></h1></div><button class="icon-button" id="settings" title="空间设置" aria-label="空间设置">···</button></header><div class="status"><span class="dot ${online ? 'on' : ''}"></span>${online ? '已同步' : (current.pending.length ? `等待同步 · ${current.pending.length} 条操作` : '离线')}<button id="refresh">刷新</button></div>${message && !online ? `<p class="notice">${escapeHtml(message)}</p>` : ''}<form id="compose" class="compose card"><textarea id="text" rows="3" placeholder="粘贴或输入文字，随时同步到其他设备…">${escapeHtml(composer)}</textarea><div class="compose-bottom"><span>纯文字 · 最多 100 KB</span><button class="primary small" type="submit">添加 <span>↑</span></button></div></form><div class="section"><div><h2>最近内容</h2><p>在所有设备上保持同步</p></div>${decoded.length ? '<button class="quiet danger" id="clear">清空</button>' : ''}</div><div class="list">${decoded.length ? decoded.map((item, index) => `<article class="item card"><p class="item-text">${escapeHtml(item.text)}</p><div class="item-bottom"><time>${escapeHtml(formatTime(item.createdAt))}</time><div><button class="quiet delete" data-index="${index}" aria-label="删除">删除</button><button class="copy" data-index="${index}">复制</button></div></div></article>`).join('') : '<div class="empty"><div class="empty-icon">▤</div><strong>这里还是空的</strong><p>从 Mac 或手机添加一段文字，它会出现在这里。</p></div>'}</div><p class="foot">端到端加密 · 仅保留最近 20 条</p></main>`;
  document.querySelector<HTMLTextAreaElement>('#text')!.oninput = event => { composer = (event.target as HTMLTextAreaElement).value; };
  if (selection) { const field = document.querySelector<HTMLTextAreaElement>('#text')!; field.focus(); field.setSelectionRange(selection[0], selection[1]); }
  document.querySelector<HTMLFormElement>('#compose')!.onsubmit = async event => {
    event.preventDefault(); const text = (document.querySelector<HTMLTextAreaElement>('#text')!).value;
    try { const data = await encrypt(current.token, text); if (space !== current) return; current.pending.push({ action: 'add', operationId: uuid(), id: uuid(), data, createdAt: new Date().toISOString() }); composer = ''; persist(); await render(); void sync(); }
    catch (error) { alert(error instanceof Error ? error.message : '添加失败'); }
  };
  document.querySelector('#settings')!.addEventListener('click', () => { configuring = true; void render(); });
  document.querySelector('#refresh')!.addEventListener('click', () => void sync());
  document.querySelector('#clear')?.addEventListener('click', () => { if (!confirm('确定清空这个空间的所有记录吗？')) return; current.pending.push({ action: 'clear', operationId: uuid() }); persist(); void render(); void sync(); });
  document.querySelectorAll<HTMLButtonElement>('.delete').forEach(button => button.onclick = () => { current.pending.push({ action: 'delete', operationId: uuid(), id: decoded[Number(button.dataset.index)].id }); persist(); void render(); void sync(); });
  document.querySelectorAll<HTMLButtonElement>('.copy').forEach(button => button.onclick = async () => { try { await navigator.clipboard.writeText(decoded[Number(button.dataset.index)].text); button.textContent = '已复制'; setTimeout(() => { button.textContent = '复制'; }, 1600); } catch { alert('无法访问剪贴板，请检查浏览器权限'); } });
}
function formatTime(value: string) { const date = new Date(value); return Number.isNaN(date.valueOf()) ? '' : new Intl.DateTimeFormat('zh-CN', { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' }).format(date); }
const params = new URLSearchParams(location.hash.slice(1));
const qrToken = params.get('token');
const qrApi = params.get('api');
if (qrToken) {
  history.replaceState(null, '', location.pathname + location.search);
  void connect(qrToken, qrApi || DEFAULT_API).catch(error => { message = error instanceof Error ? error.message : '连接失败'; void render(); });
} else {
  const token = localStorage.getItem(activeKey);
  if (token) space = openStored(token);
  void render(); void sync();
}
setInterval(() => void sync(), 5000);
document.addEventListener('visibilitychange', () => { if (!document.hidden) void sync(); });
window.addEventListener('online', () => void sync());
