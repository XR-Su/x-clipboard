export const MAX_BYTES = 100 * 1024;
export const TOKEN_RE = /^xclip1_[A-Za-z0-9_-]{43}$/;
const enc = new TextEncoder();
const dec = new TextDecoder('utf-8', { fatal: true });
const base64 = (bytes: Uint8Array) => { let s = ''; for (let i = 0; i < bytes.length; i += 8192) s += String.fromCharCode(...bytes.subarray(i, i + 8192)); return btoa(s); };
const unbase64 = (s: string) => Uint8Array.from(atob(s), c => c.charCodeAt(0));
const base64url = (bytes: Uint8Array) => base64(bytes).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
async function derive(domain: string, token: string) { return new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(`${domain}\0${token}`))); }
export async function credential(token: string) { return `xc1_${base64url(await derive('x-clipboard.auth.v1', token))}`; }
async function key(token: string) { return crypto.subtle.importKey('raw', await derive('x-clipboard.key.v1', token), 'AES-GCM', false, ['encrypt', 'decrypt']); }
export async function encrypt(token: string, value: string) {
  const plain = enc.encode(value);
  if (!plain.length || plain.length > MAX_BYTES) throw new Error('请输入不超过 100 KB 的文字');
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const body = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, await key(token), plain));
  const combined = new Uint8Array(nonce.length + body.length); combined.set(nonce); combined.set(body, nonce.length);
  return base64(combined);
}
export async function decrypt(token: string, data: string) {
  const combined = unbase64(data);
  return dec.decode(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: combined.slice(0, 12) }, await key(token), combined.slice(12)));
}
export function validEndpoint(value: string) {
  const url = new URL(value);
  if (url.username || url.password || url.hash || url.search || !(url.protocol === 'https:' || (url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)))) throw new Error('接口地址需要使用 HTTPS');
  return url.toString();
}
export type Item = { id: string; data: string; createdAt: string };
export type Operation = { action: 'add' | 'delete' | 'clear'; operationId: string; id?: string; data?: string; createdAt?: string };
export async function request(endpoint: string, token: string, body: object): Promise<any> {
  const response = await fetch(validEndpoint(endpoint), { method: 'POST', cache: 'no-store', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${await credential(token)}` }, body: JSON.stringify(body), signal: AbortSignal.timeout(15000) });
  if (!response.ok) throw new Error(response.status === 404 ? '找不到这个空间，请检查令牌和接口地址' : `同步失败 (${response.status})`);
  return response.json();
}
