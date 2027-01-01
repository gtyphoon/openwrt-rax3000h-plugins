'use strict';
import * as fs from 'fs';

const OUT_PATH = '/tmp/maofan-wallpapers.json';
const TMP_PATH = '/tmp/maofan-wallpapers.json.new';
const FLASH_DIR = '/etc/maofan';
const FLASH_PATH = '/etc/maofan/wallpapers-cache.json';
const FLASH_TMP = '/etc/maofan/wallpapers-cache.json.new';
const BING_API = 'https://cn.bing.com/HPImageArchive.aspx?format=js&idx=0&n=8&mkt=zh-CN';
// 登录/仪表盘壁纸本地缓存：/www/luci-static 在本机是 tmpfs 合并区，路由自身把
// 必应 1920x1080 图抓到本地后由 uhttpd 直接提供，电脑侧不再依赖直连 cn.bing.com。
const CACHE_DIR = '/www/luci-static/maofan/wallpapers-cache';
const CACHE_URL = '/luci-static/maofan/wallpapers-cache';

function fetch_cmd(url, out_path, timeout) {
	if (out_path == '-') {
		if (fs.access('/bin/uclient-fetch', 'x'))
			return "/bin/uclient-fetch -q -T " + timeout + " -O - '" + url + "' 2>/dev/null";
		if (fs.access('/usr/bin/uclient-fetch', 'x'))
			return "/usr/bin/uclient-fetch -q -T " + timeout + " -O - '" + url + "' 2>/dev/null";
		if (fs.access('/usr/bin/curl', 'x'))
			return "/usr/bin/curl -fsSL --max-time " + timeout + " '" + url + "' 2>/dev/null";
		return null;
	}
	if (fs.access('/bin/uclient-fetch', 'x'))
		return "/bin/uclient-fetch -q -T " + timeout + " -O '" + out_path + "' '" + url + "' 2>/dev/null";
	if (fs.access('/usr/bin/uclient-fetch', 'x'))
		return "/usr/bin/uclient-fetch -q -T " + timeout + " -O '" + out_path + "' '" + url + "' 2>/dev/null";
	if (fs.access('/usr/bin/curl', 'x'))
		return "/usr/bin/curl -fsSL --max-time " + timeout + " -o '" + out_path + "' '" + url + "' 2>/dev/null";
	return null;
}

function fetch_text(url) {
	let cmd = fetch_cmd(url, '-', 6);
	if (!cmd)
		return null;
	let p = fs.popen(cmd, 'r');
	if (!p)
		return null;
	let raw = p.read('all');
	p.close();
	return raw;
}

function fetch_image(url, dest) {
	if (substr(url, 0, 8) != 'https://')
		return false;
	for (let ch in ["'", '"', ' ', '\t', '\\', ';', '`', '$', '|'])
		if (index(url, ch) >= 0)
			return false;
	let tmp = dest + '.new';
	try { fs.unlink(tmp); } catch (e) {}
	let cmd = fetch_cmd(url, tmp, 12);
	if (!cmd)
		return false;
	system(cmd);
	let st = fs.stat(tmp);
	if (st && st.type == 'file' && (st.size ?? 0) > 4096) {
		if (fs.rename(tmp, dest))
			return true;
	}
	try { fs.unlink(tmp); } catch (e) {}
	return false;
}

function write_out(items) {
	let json_body = sprintf('%J', { updated: time(), source: 'bing', items: items });
	if (fs.writefile(TMP_PATH, json_body)) {
		fs.rename(TMP_PATH, OUT_PATH);
		return json_body;
	}
	return null;
}

let raw = fetch_text(BING_API);
if (!raw || !length(trim(raw)))
	exit(1);

let parsed = null;
try {
	parsed = json(raw);
} catch (e) {}

if (type(parsed?.images) != 'array' || !length(parsed.images))
	exit(1);

let items = [];
for (let img in parsed.images) {
	let hd_u = (type(img?.url) == 'string' && length(img.url)) ? img.url : '';
	if (length(hd_u) && substr(hd_u, 0, 1) == '/')
		hd_u = 'https://cn.bing.com' + hd_u;
	if (length(hd_u) && !match(hd_u, /^https?:\/\//))
		hd_u = '';

	let uhd_u = '';
	if (type(img?.urlbase) == 'string' && length(img.urlbase)) {
		uhd_u = img.urlbase + '_UHD.jpg';
		if (substr(uhd_u, 0, 1) == '/')
			uhd_u = 'https://cn.bing.com' + uhd_u;
		if (!match(uhd_u, /^https?:\/\//))
			uhd_u = '';
	}

	// 优先用 1920x1080（约 200-500 KB），UHD（常 3-4 MB）只作为失败回退。
	// 原实现先拉 UHD，慢网/浏览器 4 秒超时后直接掉到渐变背景，看起来像“设置没生效”。
	let u = length(hd_u) ? hd_u : uhd_u;
	if (!length(u))
		continue;
	let title = (type(img.title) == 'string' && length(trim(img.title))) ? trim(img.title) : '';
	let item = { url: u, title: title };
	if (length(uhd_u) && uhd_u != u)
		item.fallback = uhd_u;
	push(items, item);
}

if (!length(items))
	exit(1);

let cache_ready = false;
if (fs.access('/www/luci-static/maofan')) {
	if (!fs.access(CACHE_DIR)) {
		try { fs.mkdir(CACHE_DIR, 0o755); } catch (e) {}
	}
	cache_ready = !!fs.access(CACHE_DIR);
}
// 刷新期间先继续指向上一轮已缓存的本地文件（旧文件在下载完成前不会被删除）
if (cache_ready) {
	let idx = 0;
	for (let item in items) {
		let name = 'bing-' + idx + '.jpg';
		if (fs.access(CACHE_DIR + '/' + name))
			item.local = CACHE_URL + '/' + name;
		idx++;
	}
}

let json_body = write_out(items);
if (!json_body)
	exit(1);

// Persist a tiny fallback copy to flash only when the wallpaper URL list changes
// (at most ~1 write/day) so login wallpapers show immediately after a reboot (#29).
const prev_raw = fs.readfile(FLASH_PATH);
let prev_items_sig = '';
if (prev_raw) {
	try {
		let prev_parsed = json(prev_raw);
		if (type(prev_parsed?.items) == 'array')
			prev_items_sig = sprintf('%J', map(prev_parsed.items, it => ({ url: it.url, title: it.title, fallback: it.fallback })));
	} catch (e) {}
}
let next_items_sig = sprintf('%J', items);
if (next_items_sig != prev_items_sig) {
	if (!fs.access(FLASH_DIR))
		fs.mkdir(FLASH_DIR, 0o755);
	if (fs.writefile(FLASH_TMP, json_body))
		fs.rename(FLASH_TMP, FLASH_PATH);
}

// Cache the 1920x1080 images under the tmpfs static mount so browsers load
// wallpapers from the router itself. Failures are non-fatal: the remote URL
// in item.url remains as a direct fallback, and an older cached file stays usable.
if (cache_ready) {
	let idx = 0;
	for (let item in items) {
		let name = 'bing-' + idx + '.jpg';
		let dest = CACHE_DIR + '/' + name;
		fetch_image(item.url, dest);
		if (fs.access(dest))
			item.local = CACHE_URL + '/' + name;
		idx++;
	}
	write_out(items);
}
exit(0);
