'use strict';
'require view';
'require rpc';
'require dom';
'require ui';

var callGetMetrics = rpc.declare({
	object: 'luci.hwaccel',
	method: 'getMetrics'
});

var callGetFlows = rpc.declare({
	object: 'luci.hwaccel',
	method: 'getFlows'
});

var callSetConfig = rpc.declare({
	object: 'luci.hwaccel',
	method: 'setConfig',
	params: ['enable', 'age_en', 'lrn_pkt_num']
});

var callFlush = rpc.declare({
	object: 'luci.hwaccel',
	method: 'flush'
});

var callClearFail = rpc.declare({
	object: 'luci.hwaccel',
	method: 'clearFail'
});

var callSetCpu = rpc.declare({
	object: 'luci.hwaccel',
	method: 'setCpu',
	params: ['freq_khz']
});

var PROTO = { '6': 'TCP', '17': 'UDP', '1': 'ICMP', '58': 'ICMPv6' };

var FAIL_META = [
	[ 'check_cnt',          '加速检查次数',       '尝试把连接放入硬件加速的总次数' ],
	[ 'param_err',          '参数错误',           '学习库入参异常' ],
	[ 'tcp_syn',            'TCP SYN 跳过',       '握手包按设计不进硬件加速' ],
	[ 'tcp_rst',            'TCP RST 跳过',       '握手/拆链控制包，按设计不加速' ],
	[ 'tcp_fin',            'TCP FIN 跳过',       '拆链控制包，按设计不加速' ],
	[ 'set_hw_waiting',     '等待下发硬件',       '流表项等待写入硬件' ],
	[ 'br_acc_cnt_limit',   '桥接加速数上限',     '桥接加速条目达到上限被跳过' ],
	[ 'ct_ratelimit',       '连接跟踪限速',       '新建连接速率超过限制' ],
	[ 'l2_act_err',         'L2 动作错误',        '二层动作下发失败' ],
	[ 'l3_act_err',         'L3 动作错误',        '三层动作下发失败' ],
	[ 'l4_act_err',         'L4 动作错误',        '四层动作下发失败' ],
	[ 'nptv6_err',          'NPTv6 错误',         'NPTv6 地址转换无法加速' ],
	[ 'set_hw_fail',        '下发硬件失败',       '写入 PFE 硬件失败' ],
	[ 'flow_is_exist',      '流已存在',           '同一五元组已在流表中' ]
];

var state = {
	pollSec: 5,
	paused: false,
	timer: null,
	started: false,
	visBound: false,
	resizeBound: false,
	metrics: null,
	prevMetrics: null,
	prevTime: 0,
	live: null,
	flowSnap: null,
	flowSnapTime: 0,
	flows: [],
	flowsTotal: 0,
	flowCounts: { hw_acc: 0, no_acc: 0 },
	flowFilter: 'all',
	flowProto: 'all',
	flowSort: 'rate',
	flowQuery: '',
	trendMetric: 'throughput',
	trend: { throughput: [], pps: [], ratio: [] },
	selectedNode: null,
	linkEls: {},
	portKey: '',
	portEls: {},
	failEls: {},
	ctrlRefs: null,
	cpuRefs: null,
	engineRefs: {},
	cpuOptsKey: ''
};

var COLORS = {
	blue: '#3b82f6',
	green: '#16a34a',
	purple: '#9333ea',
	amber: '#d97706',
	cyan: '#0891b2',
	red: '#dc2626',
	gray: '#94a3b8'
};

var viewCSS = `
.hwaccel-root{
 --hw-bg:var(--surface-color,var(--background-color-high,#fff));
 --hw-bg-sub:var(--surface-inset,var(--surface-muted,var(--background-color-medium,#f6f8fa)));
 --hw-bg-hdr:var(--surface-muted,var(--background-color-medium,#f1f5f9));
 --hw-bg-track:var(--surface-contrast,var(--surface-active,var(--background-color-medium,#e2e8f0)));
 --hw-bg-inp:var(--input-bg,var(--surface-color,var(--background-color-high,#fff)));
 --hw-bd:var(--border-color,var(--border-color-medium,#cbd5e1));
 --hw-bd-low:var(--border-muted,var(--border-subtle,var(--border-color-low,#e2e8f0)));
 --hw-fg:var(--text-strong,var(--text-color-highest,#0f172a));
 --hw-fg-2:var(--text-color,var(--text-color-high,#1e293b));
 --hw-muted:var(--muted-text,var(--text-color-medium,#64748b));
 --hw-pri:var(--primary,var(--primary-color-high,#2563eb));
 --hw-on-pri:var(--text-on-accent,var(--on-primary-color,#fff));
 --hw-ok:#16a34a;
 --hw-warn:#d97706;
 --hw-err:#dc2626;
 --hw-wifi:#9333ea;
 --hw-cyan:#0891b2;
 display:flex;flex-direction:column;gap:14px;min-width:0;box-sizing:border-box;color:var(--hw-fg-2);
}
@media (prefers-color-scheme: dark){
 :root:not([data-argon-mode="light"]):not([data-darkmode="false"]) .hwaccel-root{
  --hw-bg:var(--surface-color,var(--background-color-high,#252526));
  --hw-bg-sub:var(--surface-inset,var(--surface-muted,var(--background-color-medium,#1e1e1e)));
  --hw-bg-hdr:var(--surface-muted,var(--background-color-medium,#2d2d2d));
  --hw-bg-track:var(--surface-contrast,var(--surface-active,var(--background-color-medium,#3c3c3c)));
  --hw-bg-inp:var(--input-bg,var(--surface-color,var(--background-color-high,#1e1e1e)));
  --hw-bd:var(--border-color,var(--border-color-medium,#3c3c3c));
  --hw-bd-low:var(--border-muted,var(--border-subtle,var(--border-color-low,#333)));
  --hw-fg:var(--text-strong,var(--text-color-highest,#e6e6e6));
  --hw-fg-2:var(--text-color,var(--text-color-high,#ccc));
  --hw-muted:var(--muted-text,var(--text-color-medium,#adb5bd));
  --hw-ok:#22c55e;
  --hw-warn:#f59e0b;
  --hw-err:#f87171;
 }
}
:root[data-argon-mode="dark"] .hwaccel-root,[data-darkmode="true"] .hwaccel-root{
 --hw-bg:var(--surface-color,var(--background-color-high,#252526));
 --hw-bg-sub:var(--surface-inset,var(--surface-muted,var(--background-color-medium,#1e1e1e)));
 --hw-bg-hdr:var(--surface-muted,var(--background-color-medium,#2d2d2d));
 --hw-bg-track:var(--surface-contrast,var(--surface-active,var(--background-color-medium,#3c3c3c)));
 --hw-bg-inp:var(--input-bg,var(--surface-color,var(--background-color-high,#1e1e1e)));
 --hw-bd:var(--border-color,var(--border-color-medium,#3c3c3c));
 --hw-bd-low:var(--border-muted,var(--border-subtle,var(--border-color-low,#333)));
 --hw-fg:var(--text-strong,var(--text-color-highest,#e6e6e6));
 --hw-fg-2:var(--text-color,var(--text-color-high,#ccc));
 --hw-muted:var(--muted-text,var(--text-color-medium,#adb5bd));
 --hw-ok:#22c55e;
 --hw-warn:#f59e0b;
 --hw-err:#f87171;
}
.hwaccel-root *{box-sizing:border-box}
.hwaccel-root .hw-mono{font-family:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;font-variant-numeric:tabular-nums}
.hwaccel-root .hw-num{font-variant-numeric:tabular-nums}
.hw-card{background:var(--hw-bg);color:var(--hw-fg-2);border:1px solid var(--hw-bd);border-radius:10px;padding:13px 15px;display:flex;flex-direction:column;gap:10px;min-width:0}
.hw-card-hdr{display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;padding-bottom:8px;border-bottom:1px solid var(--hw-bd-low)}
.hw-card-title{font-size:13.5px;font-weight:700;color:var(--hw-fg);margin:0}
.hw-card-sub{font-size:11.5px;color:var(--hw-muted);margin:2px 0 0}
.hw-muted{color:var(--hw-muted)}
.hw-text{color:var(--hw-fg-2)}
.hw-toolbar{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px;background:var(--hw-bg);border:1px solid var(--hw-bd);border-radius:10px;padding:11px 14px}
.hw-tb-left{display:flex;align-items:center;gap:10px;min-width:0}
.hw-tb-mark{width:30px;height:30px;border-radius:9px;background:linear-gradient(135deg,#3b82f6,#0891b2);color:#fff;display:flex;align-items:center;justify-content:center;font-size:15px;font-weight:800;flex-shrink:0}
.hw-tb-title{font-size:16px;font-weight:700;color:var(--hw-fg);line-height:1.25}
.hw-tb-sub{font-size:11.5px;color:var(--hw-muted);margin-top:2px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:52vw}
.hw-tb-mid{display:flex;flex-wrap:wrap;align-items:center;gap:6px}
.hw-tb-right{display:flex;flex-wrap:wrap;align-items:center;gap:6px}
.hw-pill-grp{display:inline-flex;align-items:center;padding:2px;border-radius:7px;border:1px solid var(--hw-bd);background:var(--hw-bg-sub);gap:2px}
.hw-pill{border:0;background:transparent;color:var(--hw-muted);padding:4px 9px;height:26px;line-height:1;font-size:12px;font-weight:600;border-radius:5px;cursor:pointer;margin:0;white-space:nowrap;font-family:inherit}
.hw-pill:hover{color:var(--hw-fg)}
.hw-pill-on{background:var(--hw-pri);color:var(--hw-on-pri)}
.hw-pill-on:hover{color:var(--hw-on-pri)}
.hw-btn{display:inline-flex;align-items:center;justify-content:center;gap:5px;padding:0 11px;height:30px;line-height:1;font-size:12px;font-weight:500;border-radius:6px;border:1px solid var(--hw-bd);background:var(--hw-bg-inp);color:var(--hw-fg);cursor:pointer;margin:0;white-space:nowrap;font-family:inherit}
.hw-btn:hover{border-color:var(--hw-pri)}
.hw-btn-pri{background:var(--hw-pri);border-color:var(--hw-pri);color:var(--hw-on-pri)}
.hw-btn-pri:hover{color:var(--hw-on-pri);filter:brightness(1.05)}
.hw-btn-danger{color:var(--hw-err);border-color:rgba(220,38,38,.45)}
.hw-btn-danger:hover{border-color:var(--hw-err);background:rgba(220,38,38,.08)}
.hw-badge{display:inline-flex;align-items:center;gap:4px;padding:2px 8px;border-radius:999px;font-size:10.5px;font-weight:600;white-space:nowrap;line-height:1.35}
.hw-badge-ok{background:rgba(22,163,74,.14);color:var(--hw-ok);border:1px solid rgba(22,163,74,.3)}
.hw-badge-warn{background:rgba(217,119,6,.14);color:var(--hw-warn);border:1px solid rgba(217,119,6,.3)}
.hw-badge-err{background:rgba(220,38,38,.13);color:var(--hw-err);border:1px solid rgba(220,38,38,.3)}
.hw-badge-pri{background:rgba(37,99,235,.13);color:var(--hw-pri);border:1px solid rgba(37,99,235,.28)}
.hw-badge-wifi{background:rgba(147,51,234,.13);color:var(--hw-wifi);border:1px solid rgba(147,51,234,.28)}
.hw-badge-cyan{background:rgba(8,145,178,.13);color:var(--hw-cyan);border:1px solid rgba(8,145,178,.28)}
.hw-badge-off{background:var(--hw-bg-sub);border:1px solid var(--hw-bd);color:var(--hw-muted)}
.hw-dot{width:7px;height:7px;border-radius:50%;display:inline-block;flex-shrink:0;background:currentColor}
.hw-live-dot{animation:hwPulse 1.8s ease-in-out infinite}
@keyframes hwPulse{0%,100%{opacity:1;transform:scale(1)}50%{opacity:.4;transform:scale(.82)}}
.hw-bar-track{width:100%;height:7px;border-radius:999px;background:var(--hw-bg-track);overflow:hidden;display:flex}
.hw-bar-fill{height:100%;transition:width .4s ease;border-radius:999px}
.hw-bar-ok{background:var(--hw-ok)}
.hw-bar-warn{background:var(--hw-warn)}
.hw-bar-err{background:var(--hw-err)}
.hw-bar-pri{background:var(--hw-pri)}
.hw-bar-idle{background:var(--hw-bd)}
.hw-grid-4{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px;align-items:stretch}
.hw-grid-3-2{display:grid;grid-template-columns:minmax(0,1.6fr) minmax(0,1fr);gap:12px;align-items:stretch}
.hw-grid-2{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px;align-items:stretch}
.hw-kpi{background:var(--hw-bg);border:1px solid var(--hw-bd);border-top:3px solid var(--hw-bd);border-radius:10px;padding:11px 13px 12px;display:flex;flex-direction:column;gap:7px;min-width:0}
.hw-kpi-wan{border-top-color:#3b82f6}
.hw-kpi-napt{border-top-color:var(--hw-ok)}
.hw-kpi-flows{border-top-color:#9333ea}
.hw-kpi-tbl{border-top-color:#d97706}
.hw-plat-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(155px,1fr));gap:10px}
.hw-kpi-cpu{border-top-color:#0ea5e9}
.hw-kpi-temp{border-top-color:#ef4444}
.hw-kpi-wifi{border-top-color:#14b8a6}
.hw-kpi-libs{border-top-color:#8b5cf6}
.hw-plat-extras{display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-top:10px}
.hw-plat-ctrl{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-top:10px;padding-top:9px;border-top:1px solid var(--hw-bd-low);font-size:12px}
.hw-kpi-top{display:flex;align-items:center;justify-content:space-between;gap:6px}
.hw-kpi-lbl{font-size:11.5px;color:var(--hw-muted);font-weight:600}
.hw-kpi-val{font-size:21px;font-weight:700;line-height:1.15;color:var(--hw-fg);font-variant-numeric:tabular-nums;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hw-kpi-sub{font-size:11px;color:var(--hw-muted);line-height:1.45;min-height:16px}
.hw-topo-desk{display:block;overflow:visible}
.hw-topo-stage{position:relative;width:100%;height:326px;border-radius:10px;border:1px solid var(--hw-bd);background:var(--hw-bg-sub);overflow:hidden}
.hw-topo-svg{position:absolute;inset:0;width:100%;height:100%;pointer-events:none;z-index:1}
.hw-topo-col{position:absolute;top:14px;bottom:14px;display:flex;flex-direction:column;justify-content:space-between;gap:10px;z-index:2}
.hw-topo-col-l{left:12px;width:25%}
.hw-topo-col-c{left:50%;transform:translateX(-50%);width:32%}
.hw-topo-col-r{right:12px;width:25%}
.hw-node{background:var(--hw-bg);color:var(--hw-fg-2);border:1px solid var(--hw-bd);border-left:3px solid var(--hw-bd);border-radius:8px;padding:8px 10px;cursor:pointer;transition:border-color .15s,box-shadow .15s,opacity .15s;min-width:0}
.hw-node:hover{border-color:var(--hw-pri)}
.hw-node-wan{border-left-color:#3b82f6}
.hw-node-lan{border-left-color:#16a34a}
.hw-node-wifi{border-left-color:#9333ea}
.hw-node-pfe{border-left-color:var(--hw-pri)}
.hw-node-cfe{border-left-color:#0891b2}
.hw-node-cpu{border-left-color:#d97706}
.hw-node-wg{border-left-color:#64748b}
.hw-node-sel{border-color:var(--hw-pri);box-shadow:0 0 0 2px rgba(59,130,246,.22)}
.hw-node-dim{opacity:.36}
.hw-node-top{display:flex;align-items:center;justify-content:space-between;gap:6px;margin-bottom:2px}
.hw-node-title{font-weight:700;font-size:12px;color:var(--hw-fg);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hw-node-tag{font-size:9.5px;color:var(--hw-muted);white-space:nowrap}
.hw-node-val{font-size:15px;font-weight:700;line-height:1.25;color:var(--hw-fg);font-variant-numeric:tabular-nums;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hw-node-sub{font-size:10.5px;color:var(--hw-muted);margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hw-flow-line{fill:none;stroke-width:2.2;stroke-dasharray:7 7;animation:hwDash var(--hw-spd,1.2s) linear infinite}
@keyframes hwDash{from{stroke-dashoffset:28}to{stroke-dashoffset:0}}
.hw-flow-dim{opacity:.14}
.hw-topo-insp{border-radius:8px;border:1px solid var(--hw-bd);background:var(--hw-bg-sub);padding:7px 10px;display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;font-size:11.5px;color:var(--hw-fg-2)}
.hw-topo-insp b{color:var(--hw-fg)}
.hw-topo-mob{display:none;flex-direction:column;gap:8px}
.hw-mob-step{border:1px solid var(--hw-bd);border-radius:8px;background:var(--hw-bg-sub);padding:8px 10px;display:flex;align-items:center;justify-content:space-between;gap:8px;font-size:12px;color:var(--hw-fg-2)}
.hw-mob-step strong{color:var(--hw-fg);font-variant-numeric:tabular-nums}
.hw-mob-step-pri{border-color:var(--hw-pri)}
.hw-mob-arrow{text-align:center;color:var(--hw-muted);font-size:12px;line-height:1}
.hw-mob-row2{display:grid;grid-template-columns:1fr 1fr;gap:8px;font-size:11.5px;color:var(--hw-muted)}
.hw-mob-row2 strong{color:var(--hw-fg)}
.hw-paused .hw-flow-line,.hw-paused .hw-live-dot{animation-play-state:paused}
.hw-trend-box{position:relative;width:100%;flex:1;min-height:240px;border-radius:8px;border:1px solid var(--hw-bd);background:var(--hw-bg-sub);overflow:hidden}
.hw-trend-canvas{position:absolute;inset:0;width:100%;height:100%;display:block}
.hw-trend-legend{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;font-size:11px;color:var(--hw-muted)}
.hw-port-grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px}
.hw-port-card{background:var(--hw-bg);border:1px solid var(--hw-bd);border-left:3px solid var(--hw-bd);border-radius:10px;padding:10px 12px;display:flex;flex-direction:column;gap:5px;min-width:0}
.hw-port-wan{border-left-color:#3b82f6}
.hw-port-lan{border-left-color:#16a34a}
.hw-port-wifi{border-left-color:#9333ea}
.hw-port-wg{border-left-color:#0891b2}
.hw-port-hdr{display:flex;align-items:center;justify-content:space-between;gap:6px}
.hw-port-name{font-weight:700;font-size:13px;color:var(--hw-fg)}
.hw-port-val{font-size:18px;font-weight:700;line-height:1.2;color:var(--hw-fg);font-variant-numeric:tabular-nums;white-space:nowrap}
.hw-port-val small{font-size:11px;font-weight:500;color:var(--hw-muted);margin-left:3px}
.hw-port-sub{font-size:11px;color:var(--hw-muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hw-port-foot{display:flex;justify-content:space-between;gap:6px;flex-wrap:wrap;font-size:10.5px;color:var(--hw-muted)}
.hw-port-foot b{color:var(--hw-fg-2);font-weight:600}
.hw-eng-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}
.hw-eng{border:1px solid var(--hw-bd);border-radius:9px;background:var(--hw-bg-sub);padding:10px 11px;display:flex;flex-direction:column;gap:7px;min-width:0}
.hw-eng-hdr{display:flex;align-items:center;justify-content:space-between;gap:6px}
.hw-eng-name{font-size:12.5px;font-weight:700;color:var(--hw-fg)}
.hw-eng-mod{font-size:10px;color:var(--hw-muted);font-family:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace}
.hw-eng-rows{display:flex;flex-direction:column;gap:4px;font-size:11.5px}
.hw-eng-rows>div{display:flex;align-items:center;justify-content:space-between;gap:8px}
.hw-eng-rows span{color:var(--hw-muted)}
.hw-eng-rows strong{color:var(--hw-fg);font-variant-numeric:tabular-nums;font-weight:600;text-align:right}
.hw-ctrl-list{display:flex;flex-direction:column;gap:0}
.hw-ctrl-row{display:flex;align-items:center;justify-content:space-between;gap:10px;padding:9px 0;border-bottom:1px solid var(--hw-bd-low);font-size:12px}
.hw-ctrl-row:last-child{border-bottom:0}
.hw-ctrl-title{font-weight:600;color:var(--hw-fg);font-size:12.5px}
.hw-ctrl-desc{font-size:11px;color:var(--hw-muted);margin-top:2px;line-height:1.4}
.hw-ctrl-right{display:flex;align-items:center;gap:8px;flex-shrink:0}
.hw-switch{position:relative;display:inline-block;width:40px;height:22px;flex-shrink:0}
.hw-switch input{position:absolute;opacity:0;width:0;height:0;margin:0}
.hw-slider{position:absolute;inset:0;border-radius:999px;background:var(--hw-bg-track);border:1px solid var(--hw-bd);transition:.2s;cursor:pointer}
.hw-slider:before{content:"";position:absolute;width:16px;height:16px;left:2px;top:2px;border-radius:50%;background:var(--hw-bg);box-shadow:0 1px 2px rgba(0,0,0,.25);transition:.2s}
.hw-switch input:checked+.hw-slider{background:var(--hw-ok);border-color:var(--hw-ok)}
.hw-switch input:checked+.hw-slider:before{transform:translateX(18px);background:#fff}
.hw-inp{height:30px;min-height:30px;line-height:30px;padding:0 9px;font-size:12px;border-radius:6px;border:1px solid var(--hw-bd);background:var(--hw-bg-inp);color:var(--hw-fg);margin:0;box-sizing:border-box;font-family:inherit}
.hw-inp:focus{outline:none;border-color:var(--hw-pri);box-shadow:0 0 0 2px rgba(59,130,246,.18)}
.hw-inp-sm{width:82px;text-align:right}
.hw-ctrl-actions{display:flex;flex-wrap:wrap;gap:6px;padding-top:4px}
.hw-fail-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(148px,1fr));gap:8px}
.hw-fail{background:var(--hw-bg-sub);border:1px solid var(--hw-bd);border-left:3px solid var(--hw-bd);border-radius:8px;padding:8px 10px;display:flex;flex-direction:column;gap:3px;min-width:0;transition:border-color .2s,opacity .2s}
.hw-fail-nonzero{border-left-color:var(--hw-warn)}
.hw-fail-hot{border-left-color:var(--hw-err)}
.hw-fail-zero{opacity:.55}
.hw-fail-lbl{font-size:11px;color:var(--hw-fg-2);font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hw-fail-val{font-size:17px;font-weight:700;color:var(--hw-fg);font-variant-numeric:tabular-nums}
.hw-fail-zero .hw-fail-val{color:var(--hw-muted);font-weight:600;font-size:15px}
.hw-fail-code{font-size:9.5px;color:var(--hw-muted);font-family:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace}
.hw-flow-tools{display:flex;flex-wrap:wrap;align-items:center;gap:6px}
.hw-search{height:30px;min-height:30px;padding:0 10px;font-size:12px;width:190px;border-radius:6px;border:1px solid var(--hw-bd);background:var(--hw-bg-inp);color:var(--hw-fg);margin:0;box-sizing:border-box;font-family:inherit}
.hw-search:focus{outline:none;border-color:var(--hw-pri);box-shadow:0 0 0 2px rgba(59,130,246,.18)}
.hw-sel{height:30px;min-height:30px;line-height:30px;padding:0 6px;font-size:12px;border-radius:6px;border:1px solid var(--hw-bd);background:var(--hw-bg-inp);color:var(--hw-fg);margin:0;box-sizing:border-box;font-family:inherit}
.hw-tbl-wrap{overflow:auto;max-height:470px;border:1px solid var(--hw-bd);border-radius:8px;background:var(--hw-bg)}
.hw-tbl{width:100%;min-width:820px;margin:0;border:0;border-collapse:collapse;background:var(--hw-bg);color:var(--hw-fg-2)}
.hw-tbl th,.hw-tbl td{text-align:left;padding:7px 8px;font-size:12px;vertical-align:middle;border-bottom:1px solid var(--hw-bd-low);border-left:0;border-right:0;color:var(--hw-fg-2)}
.hw-tbl thead th{position:sticky;top:0;z-index:1;background:var(--hw-bg-hdr);color:var(--hw-muted);font-size:11px;font-weight:600;white-space:nowrap;border-bottom:1px solid var(--hw-bd)}
.hw-tbl tbody tr:hover{background:var(--hw-bg-sub)}
.hw-tbl tbody tr:last-child td{border-bottom:0}
.hw-tbl .hw-num-col{text-align:right;font-variant-numeric:tabular-nums}
.hw-tbl .hw-mono{font-size:11px;white-space:nowrap}
.hw-flow-addr{display:inline-block;max-width:190px;overflow:hidden;text-overflow:ellipsis;vertical-align:bottom}
.hw-flow-path{display:flex;flex-direction:column;gap:1px;line-height:1.35}
.hw-flow-path small{font-size:10px;color:var(--hw-muted)}
.hw-tbl-foot{display:flex;flex-wrap:wrap;justify-content:space-between;gap:8px;font-size:11px;color:var(--hw-muted)}
.hw-empty{padding:22px 12px;text-align:center;color:var(--hw-muted);font-size:12px}
.hw-unavailable{padding:22px;background:var(--hw-bg);border:1px solid var(--hw-bd);border-radius:10px;color:var(--hw-fg-2)}
@media (max-width:1100px){
 .hw-grid-3-2{grid-template-columns:minmax(0,1fr)}
 .hw-grid-2{grid-template-columns:minmax(0,1fr)}
 .hw-grid-4{grid-template-columns:repeat(2,minmax(0,1fr))}
 .hw-port-grid{grid-template-columns:repeat(2,minmax(0,1fr))}
}
@media (max-width:760px){
 .hw-topo-desk{display:none}
 .hw-topo-mob{display:flex}
 .hw-tb-sub{max-width:70vw}
 .hw-eng-grid{grid-template-columns:minmax(0,1fr)}
 .hw-plat-grid{grid-template-columns:repeat(2,minmax(0,1fr))}
 .hw-kpi-val{font-size:19px}
 .hw-toolbar{padding:10px 12px}
}
@media (max-width:460px){
 .hw-grid-4{grid-template-columns:minmax(0,1fr)}
 .hw-port-grid{grid-template-columns:minmax(0,1fr)}
 .hw-mob-row2{grid-template-columns:minmax(0,1fr)}
}
`;

function fmtNum(n) {
	if (n === null || n === undefined || n === '')
		return '-';
	var s = String(n);
	return s.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

function fmtMbps(v) {
	if (v === null || v === undefined || !isFinite(v))
		return '--';
	if (v >= 1000)
		return (v / 1000).toFixed(2) + ' Gbps';
	if (v >= 100)
		return v.toFixed(1) + ' Mbps';
	return v.toFixed(2) + ' Mbps';
}

function fmtMbpsNum(v) {
	if (v === null || v === undefined || !isFinite(v))
		return '--';
	if (v >= 1000)
		return (v / 1000).toFixed(2);
	if (v >= 100)
		return v.toFixed(1);
	return v.toFixed(2);
}

function fmtMbpsUnit(v) {
	return (v !== null && v !== undefined && isFinite(v) && v >= 1000) ? 'Gbps' : 'Mbps';
}

function fmtPps(v) {
	if (v === null || v === undefined || !isFinite(v))
		return '--';
	if (v >= 1000000)
		return (v / 1000000).toFixed(2) + ' Mpps';
	if (v >= 1000)
		return (v / 1000).toFixed(2) + ' Kpps';
	return v.toFixed(0) + ' pps';
}

function fmtPpsShort(v) {
	if (v === null || v === undefined || !isFinite(v))
		return '--';
	if (v >= 1000000)
		return (v / 1000000).toFixed(2) + 'M';
	if (v >= 1000)
		return (v / 1000).toFixed(1) + 'K';
	return v.toFixed(0);
}

function fmtK(n) {
	if (n === null || n === undefined || !isFinite(n))
		return '-';
	if (n >= 1000000000)
		return (n / 1000000000).toFixed(2) + 'G';
	if (n >= 1000000)
		return (n / 1000000).toFixed(2) + 'M';
	if (n >= 1000)
		return (n / 1000).toFixed(1) + 'K';
	return String(n);
}

function fmtBytes(b) {
	if (b === null || b === undefined || !isFinite(b))
		return '-';
	if (b >= 1073741824)
		return (b / 1073741824).toFixed(2) + ' GiB';
	if (b >= 1048576)
		return (b / 1048576).toFixed(1) + ' MiB';
	if (b >= 1024)
		return (b / 1024).toFixed(1) + ' KiB';
	return b + ' B';
}

function fmtFreqKhz(khz) {
	if (khz === null || khz === undefined || !isFinite(khz))
		return '--';
	if (khz >= 1000000)
		return (khz / 1000000).toFixed(2) + ' GHz';
	return (khz / 1000).toFixed(0) + ' MHz';
}

function fmtClock(d) {
	function p(n) { return n < 10 ? '0' + n : String(n); }
	return p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
}

function endpoint(ip, port) {
	if (!ip && !port)
		return '-';
	var h = String(ip || '');
	if (h.indexOf(':') >= 0 && h.charAt(0) != '[')
		h = '[' + h + ']';
	return h + (port ? ':' + port : '');
}

function safeDelta(cur, prev) {
	if (cur === null || cur === undefined || prev === null || prev === undefined)
		return null;
	var d = cur - prev;
	return d >= 0 ? d : null;
}

function netdevMap(m) {
	var out = {};
	(m && m.netdev || []).forEach(function(nd) { out[nd.name] = nd; });
	return out;
}

function computeLive(m) {
	var live = {
		ports: {},
		wan: { rxMbps: null, txMbps: null, totalMbps: null, rxPps: null, txPps: null, totalPps: null, drops: 0 },
		lan: { totalMbps: 0, totalPps: 0 },
		wifi: { totalMbps: 0, totalPps: 0 },
		wg: { totalMbps: null, totalPps: null },
		pfePps: null,
		naptPps: null,
		cpuPps: null,
		upTocpuPps: null,
		naptShare: null,
		pfeTotal: (m && m.pfe && m.pfe.pa && m.pfe.pa.rx_total) || 0
	};
	var now = Date.now();
	var prev = state.prevMetrics;
	var dt = state.prevTime ? (now - state.prevTime) / 1000 : 0;
	var curNd = netdevMap(m);
	var prevNd = prev ? netdevMap(prev) : {};

	Object.keys(curNd).forEach(function(name) {
		var c = curNd[name], p = prevNd[name];
		var item = {
			name: name,
			rx_bytes: c.rx_bytes,
			tx_bytes: c.tx_bytes,
			rx_packets: c.rx_packets,
			tx_packets: c.tx_packets,
			drops: (c.rx_drops || 0) + (c.tx_drops || 0),
			rxMbps: null, txMbps: null, totalMbps: null,
			rxPps: null, txPps: null, totalPps: null
		};
		if (dt > 0 && p) {
			var drx = safeDelta(c.rx_bytes, p.rx_bytes);
			var dtx = safeDelta(c.tx_bytes, p.tx_bytes);
			var dprx = safeDelta(c.rx_packets, p.rx_packets);
			var dptx = safeDelta(c.tx_packets, p.tx_packets);
			if (drx !== null) { item.rxMbps = drx * 8 / dt / 1e6; item.totalMbps = (item.totalMbps || 0) + item.rxMbps; }
			if (dtx !== null) { item.txMbps = dtx * 8 / dt / 1e6; item.totalMbps = (item.totalMbps || 0) + item.txMbps; }
			if (dprx !== null) { item.rxPps = dprx / dt; item.totalPps = (item.totalPps || 0) + item.rxPps; }
			if (dptx !== null) { item.txPps = dptx / dt; item.totalPps = (item.totalPps || 0) + item.txPps; }
		}
		live.ports[name] = item;
	});

	var wanName = (m && m.wan_iface) || 'eth0';
	var wanPort = live.ports[wanName];
	if (wanPort) {
		live.wan = {
			name: wanName,
			rxMbps: wanPort.rxMbps, txMbps: wanPort.txMbps, totalMbps: wanPort.totalMbps,
			rxPps: wanPort.rxPps, txPps: wanPort.txPps, totalPps: wanPort.totalPps,
			drops: wanPort.drops
		};
	}

	Object.keys(live.ports).forEach(function(name) {
		var p = live.ports[name];
		if (name.indexOf('eth') == 0 && name != wanName) {
			if (p.totalMbps !== null) live.lan.totalMbps += p.totalMbps;
			if (p.totalPps !== null) live.lan.totalPps += p.totalPps;
		}
		if (name.indexOf('vap') == 0) {
			if (p.totalMbps !== null) live.wifi.totalMbps += p.totalMbps;
			if (p.totalPps !== null) live.wifi.totalPps += p.totalPps;
		}
		if (name == 'wg0') {
			live.wg.totalMbps = p.totalMbps;
			live.wg.totalPps = p.totalPps;
		}
	});

	var pfe = (m && m.pfe) || {};
	var pa = pfe.pa || {}, ifc = pfe.ifc || {}, napt = pfe.napt || {}, mcc = pfe.mcc || {};
	if (prev && prev.pfe && dt > 0) {
		var ppa = prev.pfe.pa || {}, pifc = prev.pfe.ifc || {}, pnapt = prev.pfe.napt || {}, pmcc = prev.pfe.mcc || {};
		var dTotal = safeDelta(pa.rx_total, ppa.rx_total);
		var dNapt = safeDelta(ifc.ifc_napt, pifc.ifc_napt);
		var dCap = safeDelta(mcc.cap_tocpu, pmcc.cap_tocpu);
		var dUp = safeDelta(napt.up_tocpu, pnapt.up_tocpu);
		if (dTotal !== null) live.pfePps = dTotal / dt;
		if (dNapt !== null) live.naptPps = dNapt / dt;
		if (dCap !== null) live.cpuPps = dCap / dt;
		if (dUp !== null) live.upTocpuPps = dUp / dt;
		if (dTotal !== null && dTotal >= 5 && dNapt !== null)
			live.naptShare = Math.max(0, Math.min(100, dNapt * 100 / dTotal));
	}
	if (live.naptShare === null && ifc.rx_total > 0)
		live.naptShare = Math.max(0, Math.min(100, (ifc.ifc_napt || 0) * 100 / ifc.rx_total));

	return live;
}

function pushTrend(live) {
	var t = state.trend;
	if (live.wan.totalMbps !== null && live.wan.totalMbps !== undefined)
		t.throughput.push(live.wan.totalMbps);
	if (live.wan.totalPps !== null && live.wan.totalPps !== undefined)
		t.pps.push(live.wan.totalPps / 1000);
	if (live.naptShare !== null && live.naptShare !== undefined)
		t.ratio.push(live.naptShare);
	[ 'throughput', 'pps', 'ratio' ].forEach(function(k) {
		if (t[k].length > 60)
			t[k] = t[k].slice(t[k].length - 60);
	});
}

function buildToolbar() {
	var pill3 = E('button', { 'class': 'hw-pill', 'data-sec': '3', 'click': function() { setPollSec(3); } }, [ '3s' ]);
	var pill5 = E('button', { 'class': 'hw-pill hw-pill-on', 'data-sec': '5', 'click': function() { setPollSec(5); } }, [ '5s' ]);
	var pill10 = E('button', { 'class': 'hw-pill', 'data-sec': '10', 'click': function() { setPollSec(10); } }, [ '10s' ]);
	state.pillEls = { '3': pill3, '5': pill5, '10': pill10 };
	var pauseBtn = E('button', { 'class': 'hw-btn', 'id': 'hw-pause-btn', 'click': function() { togglePause(); } }, [ '暂停' ]);
	state.pauseBtn = pauseBtn;
	return E('div', { 'class': 'hw-toolbar', 'id': 'hw-toolbar' }, [
		E('div', { 'class': 'hw-tb-left' }, [
			E('div', { 'class': 'hw-tb-mark' }, [ '⚡' ]),
			E('div', {}, [
				E('div', { 'class': 'hw-tb-title' }, [ '硬件加速驾驶舱' ]),
				E('div', { 'class': 'hw-tb-sub', 'id': 'hw-tb-sub' }, [ 'Hi5622 · CFE / LSW PFE · 正在读取…' ])
			])
		]),
		E('div', { 'class': 'hw-tb-mid', 'id': 'hw-tb-chips' }, [
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-chip-enable' }, [ '读取中' ]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-chip-age' }, [ '老化 --' ]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-chip-modules' }, [ '引擎 --' ])
		]),
		E('div', { 'class': 'hw-tb-right' }, [
			E('div', { 'class': 'hw-pill-grp' }, [ pill3, pill5, pill10 ]),
			pauseBtn,
			E('button', { 'class': 'hw-btn', 'click': function() { manualRefresh(); } }, [ '⟳ 刷新' ])
		])
	]);
}

function buildKpis() {
	function kpi(cls, label, valId, badge, subId, bars) {
		var children = [
			E('div', { 'class': 'hw-kpi-top' }, [
				E('span', { 'class': 'hw-kpi-lbl' }, [ label ]),
				badge
			]),
			E('div', { 'class': 'hw-kpi-val', 'id': valId }, [ '--' ]),
			E('div', { 'class': 'hw-kpi-sub', 'id': subId }, [ '等待采样…' ])
		];
		if (bars) children.push(bars);
		return E('div', { 'class': 'hw-kpi ' + cls }, children);
	}

	var wanBadge = E('span', { 'class': 'hw-badge hw-badge-pri', 'id': 'hw-kpi-wan-badge' }, [ 'WAN' ]);
	var naptBar = E('div', { 'class': 'hw-bar-track' }, [
		E('div', { 'class': 'hw-bar-fill hw-bar-ok', 'id': 'hw-kpi-napt-hw', 'style': 'width:0%' }),
		E('div', { 'class': 'hw-bar-fill hw-bar-warn', 'id': 'hw-kpi-napt-cpu', 'style': 'width:0%' })
	]);
	var flowBar = E('div', { 'class': 'hw-bar-track' }, [
		E('div', { 'class': 'hw-bar-fill hw-bar-ok', 'id': 'hw-kpi-flows-hw', 'style': 'width:0%' }),
		E('div', { 'class': 'hw-bar-fill hw-bar-idle', 'id': 'hw-kpi-flows-no', 'style': 'width:0%' })
	]);
	var tblBar = E('div', { 'class': 'hw-bar-track' }, [
		E('div', { 'class': 'hw-bar-fill hw-bar-pri', 'id': 'hw-kpi-tbl-bar', 'style': 'width:0%' })
	]);

	return E('div', { 'class': 'hw-grid-4' }, [
		kpi('hw-kpi-wan', 'WAN 实时吞吐', 'hw-kpi-wan-val', wanBadge, 'hw-kpi-wan-sub'),
		kpi('hw-kpi-napt', '硬件 NAPT 包占比', 'hw-kpi-napt-val',
			E('span', { 'class': 'hw-badge hw-badge-ok', 'id': 'hw-kpi-napt-badge' }, [ 'PFE' ]),
			'hw-kpi-napt-sub', naptBar),
		kpi('hw-kpi-flows', '硬件加速流', 'hw-kpi-flows-val',
			E('span', { 'class': 'hw-badge hw-badge-ok', 'id': 'hw-kpi-flows-badge' }, [ 'CFE' ]),
			'hw-kpi-flows-sub', flowBar),
		kpi('hw-kpi-tbl', 'CFE 流表水位', 'hw-kpi-tbl-val',
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-kpi-tbl-badge' }, [ '占用' ]),
			'hw-kpi-tbl-sub', tblBar)
	]);
}

function buildPlatform() {
	function pbox(cls, label, badgeId, valId, subId) {
		return E('div', { 'class': 'hw-kpi ' + cls }, [
			E('div', { 'class': 'hw-kpi-top' }, [
				E('span', { 'class': 'hw-kpi-lbl' }, [ label ]),
				E('span', { 'class': 'hw-badge hw-badge-off', 'id': badgeId }, [ '--' ])
			]),
			E('div', { 'class': 'hw-kpi-val', 'id': valId }, [ '--' ]),
			E('div', { 'class': 'hw-kpi-sub', 'id': subId }, [ '等待读取…' ])
		]);
	}
	var sel = E('select', { 'class': 'hw-sel', 'id': 'hw-cpu-sel' }, [
		E('option', { 'value': '' }, [ '读取中…' ])
	]);
	var btn = E('button', {
		'class': 'hw-btn hw-btn-pri',
		'id': 'hw-cpu-apply',
		'click': function() { applyCpu(); }
	}, [ '应用频点' ]);
	state.cpuRefs = { sel: sel, btn: btn };

	return E('div', { 'class': 'hw-card', 'id': 'hw-platform-card' }, [
		E('div', { 'class': 'hw-card-hdr' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-card-title' }, [ '平台健康与原厂扩展' ]),
				E('div', { 'class': 'hw-card-sub' }, [ 'CPU 调频 · SoC 温控 · 原厂 CFE 加速库（hi_cpufreq / hi_tvsensor / hi_kcfe_lrn_*）' ])
			]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-plat-summary' }, [ '--' ])
		]),
		E('div', { 'class': 'hw-plat-grid' }, [
			pbox('hw-kpi-cpu', 'CPU 运行频率', 'hw-cpu-badge', 'hw-cpu-val', 'hw-cpu-sub'),
			pbox('hw-kpi-temp', 'SoC 温度', 'hw-temp-badge', 'hw-temp-val', 'hw-temp-sub'),
			pbox('hw-kpi-wifi', 'WiFi 温度', 'hw-wifi-badge', 'hw-wifi-val', 'hw-wifi-sub'),
			pbox('hw-kpi-libs', 'CFE 加速库', 'hw-libs-badge', 'hw-libs-val', 'hw-libs-sub')
		]),
		E('div', { 'class': 'hw-plat-extras', 'id': 'hw-ext-badges' }, [
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-ext-l3' }, [ 'L3 --' ]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-ext-mc' }, [ '组播 --' ]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-ext-vxlan' }, [ 'VXLAN --' ]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-ext-hslink' }, [ 'HSLINK --' ])
		]),
		E('div', { 'class': 'hw-plat-ctrl' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-ctrl-title' }, [ 'CPU 运行频点' ]),
				E('div', { 'class': 'hw-ctrl-desc' }, [ '写入 scaling_setspeed（userspace）；选择保存在 /plugins/hwaccel/cpu_freq，开机自动恢复。' ])
			]),
			E('div', { 'class': 'hw-ctrl-right' }, [ sel, btn ])
		])
	]);
}

function node(title, tag, cls, id, valId, subId) {
	return E('div', {
		'class': 'hw-node ' + cls,
		'data-node': id,
		'click': function(ev) {
			ev.stopPropagation();
			toggleNode(id);
		}
	}, [
		E('div', { 'class': 'hw-node-top' }, [
			E('span', { 'class': 'hw-node-title' }, [ title ]),
			E('span', { 'class': 'hw-node-tag', 'id': id + '-tag' }, [ tag ])
		]),
		E('div', { 'class': 'hw-node-val', 'id': valId }, [ '--' ]),
		E('div', { 'class': 'hw-node-sub', 'id': subId }, [ '等待数据' ])
	]);
}

function buildTopology() {
	var svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
	svg.setAttribute('class', 'hw-topo-svg');
	svg.setAttribute('id', 'hw-topo-svg');

	var stage = E('div', {
		'class': 'hw-topo-stage',
		'id': 'hw-topo-stage',
		'click': function(ev) {
			if (ev.target === stage || ev.target === svg) {
				if (state.selectedNode) {
					state.selectedNode = null;
					applyTopologySelection();
				}
			}
		}
	}, [
		svg,
		E('div', { 'class': 'hw-topo-col hw-topo-col-l' }, [
			node('WAN', 'eth0', 'hw-node-wan', 'wan', 'hw-node-wan-val', 'hw-node-wan-sub'),
			node('LAN 有线', 'eth1+', 'hw-node-lan', 'lan', 'hw-node-lan-val', 'hw-node-lan-sub'),
			node('Wi-Fi', 'vap*', 'hw-node-wifi', 'wifi', 'hw-node-wifi-val', 'hw-node-wifi-sub')
		]),
		E('div', { 'class': 'hw-topo-col hw-topo-col-c' }, [
			node('LSW PFE 硬件快车道', 'NAPT', 'hw-node-pfe', 'pfe', 'hw-node-pfe-val', 'hw-node-pfe-sub'),
			node('CFE 学习流表', 'hw_acc', 'hw-node-cfe', 'cfe', 'hw-node-cfe-val', 'hw-node-cfe-sub')
		]),
		E('div', { 'class': 'hw-topo-col hw-topo-col-r' }, [
			node('CPU 控制面', '上送', 'hw-node-cpu', 'cpu', 'hw-node-cpu-val', 'hw-node-cpu-sub'),
			node('WireGuard', 'wg0', 'hw-node-wg', 'wg', 'hw-node-wg-val', 'hw-node-wg-sub')
		])
	]);

	var mob = E('div', { 'class': 'hw-topo-mob' }, [
		E('div', { 'class': 'hw-mob-step' }, [ E('span', {}, [ 'WAN · ', E('span', { 'id': 'hw-mob-wan-name' }, [ 'eth0' ]) ]), E('strong', { 'id': 'hw-mob-wan' }, [ '--' ]) ]),
		E('div', { 'class': 'hw-mob-arrow' }, [ '↓' ]),
		E('div', { 'class': 'hw-mob-step hw-mob-step-pri' }, [ E('span', {}, [ 'LSW PFE 硬件快车道' ]), E('strong', { 'id': 'hw-mob-pfe' }, [ '--' ]) ]),
		E('div', { 'class': 'hw-mob-arrow' }, [ '↓' ]),
		E('div', { 'class': 'hw-mob-step' }, [ E('span', {}, [ 'CPU 控制面 · 上送' ]), E('strong', { 'id': 'hw-mob-cpu' }, [ '--' ]) ]),
		E('div', { 'class': 'hw-mob-row2' }, [
			E('span', {}, [ 'LAN 有线 ', E('strong', { 'id': 'hw-mob-lan' }, [ '--' ]) ]),
			E('span', {}, [ 'Wi-Fi ', E('strong', { 'id': 'hw-mob-wifi' }, [ '--' ]) ]),
			E('span', {}, [ 'CFE 流表 ', E('strong', { 'id': 'hw-mob-cfe' }, [ '--' ]) ]),
			E('span', {}, [ 'WG ', E('strong', { 'id': 'hw-mob-wg' }, [ '--' ]) ])
		])
	]);

	return E('div', { 'class': 'hw-card hw-topo-card' }, [
		E('div', { 'class': 'hw-card-hdr' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-card-title' }, [ '实时转发通路' ]),
				E('div', { 'class': 'hw-card-sub' }, [ 'Hi5622 数据路径 · 点击节点高亮链路' ])
			]),
			E('span', { 'class': 'hw-badge hw-badge-ok' }, [ E('span', { 'class': 'hw-dot hw-live-dot' }), 'LIVE' ])
		]),
		E('div', { 'class': 'hw-topo-desk' }, [ stage ]),
		mob,
		E('div', { 'class': 'hw-topo-insp', 'id': 'hw-topo-insp' }, [ '正在读取转发指标…' ])
	]);
}

function buildTrend() {
	var btns = [
		[ 'throughput', '吞吐' ],
		[ 'pps', '包速率' ],
		[ 'ratio', 'NAPT 占比' ]
	].map(function(it) {
		return E('button', {
			'class': 'hw-pill' + (state.trendMetric == it[0] ? ' hw-pill-on' : ''),
			'data-metric': it[0],
			'click': function(ev) { setTrendMetric(it[0]); }
		}, [ it[1] ]);
	});
	state.trendBtns = {};
	btns.forEach(function(b) { state.trendBtns[b.getAttribute('data-metric')] = b; });

	return E('div', { 'class': 'hw-card hw-trend-card' }, [
		E('div', { 'class': 'hw-card-hdr' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-card-title' }, [ '实时趋势' ]),
				E('div', { 'class': 'hw-card-sub', 'id': 'hw-trend-sub' }, [ '最近 0 / 60 个采样点' ])
			]),
			E('div', { 'class': 'hw-pill-grp' }, btns)
		]),
		E('div', { 'class': 'hw-trend-box' }, [
			E('canvas', { 'class': 'hw-trend-canvas', 'id': 'hw-trend-canvas' })
		]),
		E('div', { 'class': 'hw-trend-legend', 'id': 'hw-trend-legend' }, [ '采样间隔 5s' ])
	]);
}

function engTile(key, name, mod, labels) {
	labels = labels || [ '学习流表', '占用水位', '参数' ];
	return E('div', { 'class': 'hw-eng' }, [
		E('div', { 'class': 'hw-eng-hdr' }, [
			E('span', { 'class': 'hw-eng-name' }, [ name ]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-eng-' + key + '-badge' }, [ '--' ])
		]),
		E('div', { 'class': 'hw-eng-mod' }, [ mod ]),
		E('div', { 'class': 'hw-eng-rows' }, [
			E('div', {}, [ E('span', {}, [ labels[0] ]), E('strong', { 'id': 'hw-eng-' + key + '-r1' }, [ '--' ]) ]),
			E('div', {}, [ E('span', {}, [ labels[1] ]), E('strong', { 'id': 'hw-eng-' + key + '-r2' }, [ '--' ]) ]),
			E('div', {}, [ E('span', {}, [ labels[2] ]), E('strong', { 'id': 'hw-eng-' + key + '-r3' }, [ '--' ]) ])
		]),
		E('div', { 'class': 'hw-bar-track' }, [
			E('div', { 'class': 'hw-bar-fill hw-bar-pri', 'id': 'hw-eng-' + key + '-bar', 'style': 'width:0%' })
		])
	]);
}

function buildEngines() {
	return E('div', { 'class': 'hw-card' }, [
		E('div', { 'class': 'hw-card-hdr' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-card-title' }, [ '加速引擎与流表' ]),
				E('div', { 'class': 'hw-card-sub' }, [ '原厂内核模块状态 · 数据来自 /proc/hsan' ])
			]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-eng-summary' }, [ '--' ])
		]),
		E('div', { 'class': 'hw-eng-grid' }, [
			engTile('cfe', 'CFE 学习引擎', 'hi_kcfe_lrn', [ '已用条目', '水位峰值', '学习参数' ]),
			engTile('l4', 'L4 加速引擎', 'hi_kcfe_lrn_l4', [ '学习阈值', '加速检查', '下发失败' ]),
			engTile('pfe', 'LSW PFE 引擎', 'hi_lsw_pfe', [ 'NAPT 命中', '收包总量', '上送 CPU' ]),
			engTile('dp', 'LSW DP 引擎', 'hi_lsw_dp', [ 'IPv4 流表', '占用峰值', '状态' ])
		])
	]);
}

function buildControls() {
	var chkEnable = E('input', {
		'type': 'checkbox',
		'id': 'hwaccel-enable',
		'change': function(ev) { applyConfig({ enable: ev.target.checked ? 1 : 0 }); }
	});
	var chkAge = E('input', {
		'type': 'checkbox',
		'id': 'hwaccel-age',
		'change': function(ev) { applyConfig({ age_en: ev.target.checked ? 1 : 0 }); }
	});
	var inpThr = E('input', {
		'type': 'text',
		'id': 'hwaccel-pktnum',
		'class': 'hw-inp hw-inp-sm',
		'value': '5',
		'inputmode': 'numeric'
	});
	state.ctrlRefs = { en: chkEnable, age: chkAge, thr: inpThr };

	return E('div', { 'class': 'hw-card' }, [
		E('div', { 'class': 'hw-card-hdr' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-card-title' }, [ '控制中心' ]),
				E('div', { 'class': 'hw-card-sub' }, [ '写入 /proc/hsan 即时生效' ])
			]),
			E('div', { 'class': 'hw-flow-tools' }, [
				E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-ctrl-en-badge' }, [ '加速 --' ]),
				E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-ctrl-age-badge' }, [ '老化 --' ])
			])
		]),
		E('div', { 'class': 'hw-ctrl-list' }, [
			E('div', { 'class': 'hw-ctrl-row' }, [
				E('div', {}, [
					E('div', { 'class': 'hw-ctrl-title' }, [ '启用硬件加速（CFE 流学习）' ]),
					E('div', { 'class': 'hw-ctrl-desc' }, [ '总开关 /proc/hsan/cfe/lrn/enable。关闭后新连接全部走 CPU 软件转发。' ])
				]),
				E('div', { 'class': 'hw-ctrl-right' }, [
					E('label', { 'class': 'hw-switch' }, [ chkEnable, E('span', { 'class': 'hw-slider' }) ])
				])
			]),
			E('div', { 'class': 'hw-ctrl-row' }, [
				E('div', {}, [
					E('div', { 'class': 'hw-ctrl-title' }, [ '启用流表老化（age_en）' ]),
					E('div', { 'class': 'hw-ctrl-desc' }, [ '关闭后已学习的加速流不会自动老化回收。' ])
				]),
				E('div', { 'class': 'hw-ctrl-right' }, [
					E('label', { 'class': 'hw-switch' }, [ chkAge, E('span', { 'class': 'hw-slider' }) ])
				])
			]),
			E('div', { 'class': 'hw-ctrl-row' }, [
				E('div', {}, [
					E('div', { 'class': 'hw-ctrl-title' }, [ '学习包数阈值（lrn_pkt_num）' ]),
					E('div', { 'class': 'hw-ctrl-desc' }, [ '新连接至少经过多少个数据包后下发硬件，默认 5。' ])
				]),
				E('div', { 'class': 'hw-ctrl-right' }, [
					inpThr,
					E('button', {
						'class': 'hw-btn hw-btn-pri',
						'click': function() {
							var v = +inpThr.value;
							if (!(v >= 1 && v <= 65535) || v != Math.floor(v)) {
								ui.addNotification(null, E('p', [ '学习包数阈值需为 1–65535 的整数' ]), 'error');
								return;
							}
							applyConfig({ lrn_pkt_num: v });
						}
					}, [ '保存' ])
				])
			])
		]),
		E('div', { 'class': 'hw-ctrl-actions' }, [
			E('button', { 'class': 'hw-btn hw-btn-danger', 'click': function() { handleFlush(); } }, [ '清空加速流表' ]),
			E('button', { 'class': 'hw-btn', 'click': function() { handleClearFail(); } }, [ '清零失败计数' ]),
			E('button', { 'class': 'hw-btn', 'click': function() { manualRefresh(); } }, [ '刷新数据' ])
		])
	]);
}

function buildFailures() {
	var cards = FAIL_META.map(function(meta) {
		var key = meta[0], label = meta[1], desc = meta[2];
		var val = E('div', { 'class': 'hw-fail-val' }, [ '0' ]);
		var root = E('div', { 'class': 'hw-fail hw-fail-zero', 'title': desc }, [
			E('div', { 'class': 'hw-fail-lbl' }, [ label ]),
			val,
			E('div', { 'class': 'hw-fail-code' }, [ key ])
		]);
		state.failEls[key] = { root: root, val: val };
		return root;
	});
	return E('div', { 'class': 'hw-card' }, [
		E('div', { 'class': 'hw-card-hdr' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-card-title' }, [ '未进入硬件加速的原因统计' ]),
				E('div', { 'class': 'hw-card-sub' }, [ '/proc/hsan/cfe/l4/acc_fail_dump · SYN/RST/FIN 属握手控制包，不加速是正常设计' ])
			]),
			E('span', { 'class': 'hw-badge hw-badge-off', 'id': 'hw-fail-summary' }, [ '--' ])
		]),
		E('div', { 'class': 'hw-fail-grid' }, cards)
	]);
}

function buildFlowsCard() {
	var pills = [
		[ 'all', '全部' ],
		[ 'hw', '硬件加速' ],
		[ 'sw', '未加速' ]
	].map(function(it) {
		return E('button', {
			'class': 'hw-pill' + (state.flowFilter == it[0] ? ' hw-pill-on' : ''),
			'data-filter': it[0],
			'click': function(ev) {
				state.flowFilter = it[0];
				updateFlowPills();
				renderFlowTable();
			}
		}, [ it[1] ]);
	});
	state.flowFilterBtns = pills;

	var selProto = E('select', {
		'class': 'hw-sel',
		'change': function(ev) { state.flowProto = ev.target.value; renderFlowTable(); }
	}, [
		E('option', { 'value': 'all' }, [ '全部类型' ]),
		E('option', { 'value': 'ipv4' }, [ 'IPv4' ]),
		E('option', { 'value': 'ipv6' }, [ 'IPv6' ]),
		E('option', { 'value': 'tcp' }, [ 'TCP' ]),
		E('option', { 'value': 'udp' }, [ 'UDP' ])
	]);
	var selSort = E('select', {
		'class': 'hw-sel',
		'change': function(ev) { state.flowSort = ev.target.value; renderFlowTable(); }
	}, [
		E('option', { 'value': 'rate' }, [ '按包速率' ]),
		E('option', { 'value': 'pkts' }, [ '按包数' ]),
		E('option', { 'value': 'status' }, [ '硬件优先' ])
	]);
	var inpSearch = E('input', {
		'type': 'search',
		'class': 'hw-search',
		'placeholder': '搜索 IP / 端口 / flow_id',
		'input': function(ev) {
			state.flowQuery = (ev.target.value || '').trim().toLowerCase();
			renderFlowTable();
		}
	});

	var head = E('tr', {}, [
		E('th', {}, [ '状态' ]),
		E('th', {}, [ '协议' ]),
		E('th', {}, [ '源地址:端口' ]),
		E('th', {}, [ '目标地址:端口' ]),
		E('th', {}, [ '路径 / 方向 / 匹配库' ]),
		E('th', { 'class': 'hw-num-col' }, [ '包数' ]),
		E('th', { 'class': 'hw-num-col' }, [ '包速率' ]),
		E('th', {}, [ 'flow_id' ])
	]);
	var tbody = E('tbody', { 'id': 'hw-flow-body' }, []);

	var table = E('table', { 'class': 'hw-tbl' }, [
		E('thead', {}, [ head ]),
		tbody
	]);

	return E('div', { 'class': 'hw-card' }, [
		E('div', { 'class': 'hw-card-hdr' }, [
			E('div', {}, [
				E('div', { 'class': 'hw-card-title', 'id': 'hw-flow-title' }, [ '硬件流明细' ]),
				E('div', { 'class': 'hw-card-sub', 'id': 'hw-flow-sub' }, [ 'CFE 学习流表 · 单流速率按包数差计算' ])
			]),
			E('div', { 'class': 'hw-flow-tools' }, [
				E('div', { 'class': 'hw-pill-grp' }, pills),
				selProto,
				selSort,
				inpSearch
			])
		]),
		E('div', { 'class': 'hw-tbl-wrap' }, [ table ]),
		E('div', { 'class': 'hw-tbl-foot', 'id': 'hw-flow-foot' }, [ '等待读取流表…' ])
	]);
}

function buildPortCard(name, role) {
	var valNum = E('span', {}, [ '--' ]);
	var valUnit = E('small', {}, [ 'Mbps' ]);
	var sub = E('div', { 'class': 'hw-port-sub' }, [ '↓ -- · ↑ --' ]);
	var rxEl = E('span', {}, [ 'RX ', E('b', {}, [ '--' ]) ]);
	var txEl = E('span', {}, [ 'TX ', E('b', {}, [ '--' ]) ]);
	var dropEl = E('span', {}, [ '丢包 ', E('b', {}, [ '0' ]) ]);
	var badgeCls = role.cls == 'wan' ? 'hw-badge-pri' : role.cls == 'wifi' ? 'hw-badge-wifi' : role.cls == 'wg' ? 'hw-badge-cyan' : 'hw-badge-ok';
	var card = E('div', { 'class': 'hw-port-card hw-port-' + role.cls }, [
		E('div', { 'class': 'hw-port-hdr' }, [
			E('span', { 'class': 'hw-port-name' }, [ name ]),
			E('span', { 'class': 'hw-badge ' + badgeCls }, [ role.label ])
		]),
		E('div', { 'class': 'hw-port-val' }, [ valNum, valUnit ]),
		sub,
		E('div', { 'class': 'hw-port-foot' }, [ rxEl, txEl, dropEl ])
	]);
	state.portEls[name] = {
		root: card, valNum: valNum, valUnit: valUnit, sub: sub,
		rxVal: rxEl.lastChild, txVal: txEl.lastChild, dropVal: dropEl.lastChild
	};
	return card;
}

function portRole(name, m) {
	if (name == ((m && m.wan_iface) || 'eth0'))
		return { cls: 'wan', label: 'WAN' };
	if (name.indexOf('vap') == 0)
		return { cls: 'wifi', label: 'Wi-Fi' };
	if (name == 'wg0')
		return { cls: 'wg', label: 'VPN' };
	return { cls: 'lan', label: 'LAN' };
}

function ensurePortCards(m) {
	var names = [];
	var seen = {};
	var wan = (m && m.wan_iface) || 'eth0';
	var active = {};
	(m && m.netdev || []).forEach(function(nd) { active[nd.name] = nd; });
	function add(n) {
		if (!n || seen[n] || !active[n]) return;
		seen[n] = true;
		names.push(n);
	}
	add(wan);
	Object.keys(active).forEach(function(n) {
		if (n.indexOf('eth') == 0 && n != wan && ((active[n].rx_bytes || 0) + (active[n].tx_bytes || 0) > 0)) add(n);
	});
	Object.keys(active).forEach(function(n) {
		if (n.indexOf('vap') == 0 && ((active[n].rx_bytes || 0) + (active[n].tx_bytes || 0) > 0)) add(n);
	});
	if (active['wg0']) add('wg0');

	var key = names.join(',');
	if (state.portKey === key)
		return;
	state.portKey = key;
	state.portEls = {};
	var wrap = document.getElementById('hw-ports');
	if (!wrap) return;
	while (wrap.firstChild) wrap.removeChild(wrap.firstChild);
	names.forEach(function(n) {
		wrap.appendChild(buildPortCard(n, portRole(n, m)));
	});
}

function buildRoot() {
	return E('div', { 'class': 'hwaccel-root', 'id': 'hwaccel-root' }, [
		buildToolbar(),
		buildKpis(),
		buildPlatform(),
		E('div', { 'class': 'hw-grid-3-2' }, [
			buildTopology(),
			buildTrend()
		]),
		E('div', { 'class': 'hw-card' }, [
			E('div', { 'class': 'hw-card-hdr' }, [
				E('div', {}, [
					E('div', { 'class': 'hw-card-title' }, [ '接口实时速率' ]),
					E('div', { 'class': 'hw-card-sub' }, [ '/proc/net/dev 前后两次采样差 · 仅统计非回环接口' ])
				])
			]),
			E('div', { 'class': 'hw-port-grid', 'id': 'hw-ports' }, [
				E('div', { 'class': 'hw-empty' }, [ '等待读取接口计数…' ])
			])
		]),
		E('div', { 'class': 'hw-grid-2' }, [
			buildEngines(),
			buildControls()
		]),
		buildFailures(),
		buildFlowsCard()
	]);
}

function setText(id, text) {
	var el = document.getElementById(id);
	if (el) el.textContent = text;
}

function setBadge(id, text, cls) {
	var el = document.getElementById(id);
	if (!el) return;
	el.textContent = text;
	el.className = 'hw-badge ' + cls;
}

function updateToolbar(m, ts) {
	var mod = (m && m.modules) || {};
	var modCount = (mod.lrn ? 1 : 0) + (mod.lrn_l4 ? 1 : 0) + (mod.pfe ? 1 : 0) + (mod.dp ? 1 : 0);
	var sub = document.getElementById('hw-tb-sub');
	if (sub) {
		sub.textContent = 'Hi5622 · CFE / LSW PFE · 最近刷新 ' + fmtClock(ts) +
			(state.paused ? ' · 已暂停' : ' · 每 ' + state.pollSec + 's 刷新');
	}
	var en = m && m.enable == 1;
	setBadge('hw-chip-enable', en ? '加速已开启' : '加速已关闭', en ? 'hw-badge-ok' : 'hw-badge-off');
	var age = m && m.age_en == 1;
	setBadge('hw-chip-age', age ? '老化已开启' : '老化已关闭', age ? 'hw-badge-ok' : 'hw-badge-off');
	setBadge('hw-chip-modules', '引擎 ' + modCount + '/4 在线', modCount == 4 ? 'hw-badge-pri' : 'hw-badge-warn');
}

function updateKpis(m, live) {
	var fc = (m && m.flow_counts) || { hw_acc: 0, no_acc: 0 };
	var fs = (m && m.flow_stat) || { total: 0, alloc: 0, peak: 0 };
	var lsw = (m && m.lsw_ipv4) || { total: 0, alloc: 0, peak: 0 };
	var all = (fc.hw_acc || 0) + (fc.no_acc || 0);
	var flowPct = all ? Math.min(100, Math.max(0, fc.hw_acc * 100 / all)) : 0;
	var tblPct = fs.total ? Math.min(100, Math.max(0, fs.alloc * 100 / fs.total)) : 0;

	var wanName = (m && m.wan_iface) || 'eth0';
	setBadge('hw-kpi-wan-badge', 'WAN · ' + wanName, 'hw-badge-pri');
	setText('hw-kpi-wan-val', fmtMbps(live.wan.totalMbps));
	var wanSub = live.wan.totalMbps === null
		? '等待下一次采样计算速率…'
		: '↓ ' + fmtMbps(live.wan.rxMbps) + ' · ↑ ' + fmtMbps(live.wan.txMbps) +
		  ' · 包速率 ' + (live.wan.totalPps !== null ? fmtPps(live.wan.totalPps) : '--') +
		  ' · 丢包 ' + fmtNum(live.wan.drops || 0);
	setText('hw-kpi-wan-sub', wanSub);

	var share = live.naptShare;
	setText('hw-kpi-napt-val', share === null ? '--' : share.toFixed(1) + '%');
	setText('hw-kpi-napt-sub',
		'近5s占比 · PFE ' + (live.pfePps === null ? '--' : fmtPps(live.pfePps)) +
		' · 上送 CPU ' + (live.cpuPps === null ? '--' : fmtPpsShort(live.cpuPps) + ' pps'));
	if (share !== null) {
		var hw = document.getElementById('hw-kpi-napt-hw');
		var cpu = document.getElementById('hw-kpi-napt-cpu');
		if (hw) hw.style.width = share.toFixed(1) + '%';
		if (cpu) cpu.style.width = Math.max(0, Math.min(100 - share, ((m.pfe && m.pfe.ifc && m.pfe.ifc.rx_total) ? (m.pfe.ifc.ifc_tocpu || 0) * 100 / m.pfe.ifc.rx_total : 0))).toFixed(1) + '%';
	}

	setText('hw-kpi-flows-val', fmtNum(fc.hw_acc) + ' 条');
	setText('hw-kpi-flows-sub', '共 ' + fmtNum(all) + ' 条流 · 加速率 ' + flowPct.toFixed(1) + '% · 未加速 ' + fmtNum(fc.no_acc));
	var fh = document.getElementById('hw-kpi-flows-hw');
	var fn = document.getElementById('hw-kpi-flows-no');
	if (fh) fh.style.width = flowPct.toFixed(1) + '%';
	if (fn) fn.style.width = Math.max(0, 100 - flowPct).toFixed(1) + '%';
	setBadge('hw-kpi-flows-badge', '加速率 ' + flowPct.toFixed(1) + '%', flowPct >= 80 ? 'hw-badge-ok' : flowPct >= 50 ? 'hw-badge-warn' : 'hw-badge-off');

	setText('hw-kpi-tbl-val', fmtNum(fs.alloc) + ' / ' + fmtNum(fs.total));
	setText('hw-kpi-tbl-sub', '峰值 ' + fmtNum(fs.peak) + ' · 占用 ' + tblPct.toFixed(2) + '% · LSW IPv4 ' + fmtNum(lsw.alloc) + '/' + fmtNum(lsw.total));
	var tb = document.getElementById('hw-kpi-tbl-bar');
	if (tb) {
		tb.style.width = tblPct.toFixed(2) + '%';
		tb.style.minWidth = tblPct > 0 ? '3px' : '0';
	}
	setBadge('hw-kpi-tbl-badge', '占用 ' + tblPct.toFixed(2) + '%', tblPct >= 80 ? 'hw-badge-err' : tblPct >= 50 ? 'hw-badge-warn' : 'hw-badge-off');
}

function updatePorts(m, live) {
	ensurePortCards(m);
	Object.keys(state.portEls).forEach(function(name) {
		var e = state.portEls[name];
		var p = live.ports[name];
		if (!e || !p) return;
		var total = p.totalMbps;
		if (total === null || total === undefined) {
			e.valNum.textContent = '--';
			e.valUnit.textContent = 'Mbps';
		} else {
			e.valNum.textContent = fmtMbpsNum(total);
			e.valUnit.textContent = fmtMbpsUnit(total);
		}
		e.sub.textContent = (p.rxMbps === null ? '↓ --' : '↓ ' + fmtMbps(p.rxMbps)) +
			' · ' + (p.txMbps === null ? '↑ --' : '↑ ' + fmtMbps(p.txMbps));
		e.rxVal.textContent = p.rxPps === null ? '--' : fmtPpsShort(p.rxPps) + ' pps';
		e.txVal.textContent = p.txPps === null ? '--' : fmtPpsShort(p.txPps) + ' pps';
		e.dropVal.textContent = fmtNum(p.drops);
		e.dropVal.style.color = (p.drops > 0) ? 'var(--hw-err)' : '';
	});
}

function updateNode(id, val, sub) {
	var v = document.getElementById(id + '-val');
	var s = document.getElementById(id + '-sub');
	if (v) v.textContent = val;
	if (s) s.textContent = sub;
}

function updateTopology(m, live) {
	var wanName = (m && m.wan_iface) || 'eth0';
	var wanTag = document.getElementById('wan-tag');
	if (wanTag) wanTag.textContent = wanName;
	var mobWanName = document.getElementById('hw-mob-wan-name');
	if (mobWanName) mobWanName.textContent = wanName;

	var wanVal = fmtMbps(live.wan.totalMbps);
	var wanUnit = (live.wan.rxMbps >= 1000 || live.wan.txMbps >= 1000) ? 'Gbps' : 'Mbps';
	var wanSub = live.wan.totalMbps === null ? '等待采样' : '↓' + fmtMbpsNum(live.wan.rxMbps) + ' ↑' + fmtMbpsNum(live.wan.txMbps) + ' ' + wanUnit;
	updateNode('hw-node-wan', wanVal, wanSub);

	var lanVal = fmtMbps(live.lan.totalMbps);
	updateNode('hw-node-lan', lanVal, '有线合计 · ' + fmtPps(live.lan.totalPps));
	updateNode('hw-node-wifi', fmtMbps(live.wifi.totalMbps), '无线合计 · ' + fmtPps(live.wifi.totalPps));

	var share = live.naptShare;
	var pfeVal = share === null ? '--' : share.toFixed(1) + '%';
	var pfeSub = 'NAPT · ' + (live.pfePps === null ? '--' : fmtPps(live.pfePps));
	updateNode('hw-node-pfe', pfeVal, pfeSub);

	var fc = (m && m.flow_counts) || { hw_acc: 0, no_acc: 0 };
	var all = (fc.hw_acc || 0) + (fc.no_acc || 0);
	var flowPct = all ? (fc.hw_acc * 100 / all).toFixed(1) + '%' : '--';
	updateNode('hw-node-cfe', fmtNum(fc.hw_acc) + ' / ' + fmtNum(all), '加速率 ' + flowPct + ' · 共 ' + fmtNum(m && m.flows_total || all));

	var cpuVal = live.cpuPps === null ? '--' : fmtPps(live.cpuPps);
	updateNode('hw-node-cpu', cpuVal, 'NAPT 上送 ' + (live.upTocpuPps === null ? '--' : fmtPps(live.upTocpuPps)));

	var wgPort = live.ports && live.ports['wg0'];
	var wgVal = wgPort ? fmtMbps(wgPort.totalMbps) : '--';
	updateNode('hw-node-wg', wgVal, wgPort ? '软件加密隧道' : '未安装 wg0');

	setText('hw-mob-wan', wanVal);
	setText('hw-mob-pfe', pfeVal + ' · ' + (live.pfePps === null ? '--' : fmtPps(live.pfePps)));
	setText('hw-mob-cpu', cpuVal);
	setText('hw-mob-lan', fmtMbps(live.lan.totalMbps));
	setText('hw-mob-wifi', fmtMbps(live.wifi.totalMbps));
	setText('hw-mob-cfe', fmtNum(fc.hw_acc) + ' / ' + fmtNum(all));
	setText('hw-mob-wg', wgVal);

	var insp = document.getElementById('hw-topo-insp');
	if (insp) {
		var title = state.selectedNode ? '已选中：' + nodeLabel(state.selectedNode) + '（再次点击节点取消高亮）' : '点击任意节点可单独高亮其转发链路';
		insp.innerHTML = '';
		insp.appendChild(E('span', {}, [ title ]));
		var right = E('span', {}, [
			'PFE 累计 ', E('b', {}, [ fmtNum(live.pfeTotal) ]),
			' 包 · 硬件 NAPT ', E('b', {}, [ fmtNum((m.pfe && m.pfe.ifc) ? m.pfe.ifc.ifc_napt : 0) ]),
			' · 上送 CPU ', E('b', {}, [ fmtNum((m.pfe && m.pfe.mcc) ? m.pfe.mcc.cap_tocpu : 0) ])
		]);
		insp.appendChild(right);
	}
}

function nodeLabel(id) {
	var map = {
		wan: 'WAN ' + ((state.metrics && state.metrics.wan_iface) || 'eth0'),
		lan: 'LAN 有线',
		wifi: 'Wi-Fi',
		pfe: 'LSW PFE 硬件快车道',
		cfe: 'CFE 学习流表',
		cpu: 'CPU 控制面',
		wg: 'WireGuard wg0'
	};
	return map[id] || id;
}

function linkDefs(live) {
	var wanRate = (live.wan && live.wan.totalMbps) || 0;
	var lanRate = (live.lan && live.lan.totalMbps) || 0;
	var wifiRate = (live.wifi && live.wifi.totalMbps) || 0;
	var wgRate = (live.wg && live.wg.totalMbps) || 0;
	var pfeRate = live.pfePps || 0;
	var cpuRate = live.cpuPps || 0;
	return [
		{ id: 'wan-pfe', from: 'wan', to: 'pfe', rate: wanRate, hot: 100, color: COLORS.blue },
		{ id: 'lan-pfe', from: 'lan', to: 'pfe', rate: lanRate, hot: 100, color: COLORS.green },
		{ id: 'wifi-pfe', from: 'wifi', to: 'pfe', rate: wifiRate, hot: 100, color: COLORS.purple },
		{ id: 'pfe-cfe', from: 'pfe', to: 'cfe', rate: pfeRate, hot: 2000, color: COLORS.cyan, vertical: true },
		{ id: 'pfe-cpu', from: 'pfe', to: 'cpu', rate: cpuRate, hot: 500, color: COLORS.amber },
		{ id: 'cpu-wg', from: 'cpu', to: 'wg', rate: wgRate, hot: 10, color: COLORS.cyan, vertical: true }
	];
}

function nodeRect(stage, id) {
	var el = document.querySelector('.hw-node[data-node="' + id + '"]');
	if (!el) return null;
	var s = stage.getBoundingClientRect();
	var r = el.getBoundingClientRect();
	return { l: r.left - s.left, r: r.right - s.left, t: r.top - s.top, b: r.bottom - s.top, cy: (r.top + r.bottom) / 2 - s.top, cx: (r.left + r.right) / 2 - s.left };
}

function drawTopologyGeometry() {
	var svg = document.getElementById('hw-topo-svg');
	var stage = document.getElementById('hw-topo-stage');
	if (!svg || !stage) return;
	var s = stage.getBoundingClientRect();
	if (s.width < 20 || s.height < 20) return;
	while (svg.firstChild) svg.removeChild(svg.firstChild);
	svg.setAttribute('viewBox', '0 0 ' + s.width + ' ' + s.height);
	state.linkEls = {};
	var links = state.live ? linkDefs(state.live) : linkDefs({ wan: {}, lan: {}, wifi: {}, wg: {}, pfePps: 0, cpuPps: 0 });
	links.forEach(function(link) {
		var a = nodeRect(stage, link.from);
		var b = nodeRect(stage, link.to);
		if (!a || !b) return;
		var d;
		if (link.vertical) {
			var x = (a.cx + b.cx) / 2;
			d = 'M ' + x + ' ' + a.b + ' C ' + x + ' ' + (a.b + 22) + ', ' + x + ' ' + (b.t - 22) + ', ' + x + ' ' + b.t;
		} else if (a.r <= b.l) {
			var dx = Math.max(18, Math.min(34, (b.l - a.r) * 0.65));
			d = 'M ' + a.r + ' ' + a.cy + ' C ' + (a.r + dx) + ' ' + a.cy + ', ' + (b.l - dx) + ' ' + b.cy + ', ' + b.l + ' ' + b.cy;
		} else {
			var dy = Math.max(20, (b.cy - a.cy) * 0.5);
			d = 'M ' + a.cx + ' ' + a.b + ' C ' + a.cx + ' ' + (a.b + dy) + ', ' + b.cx + ' ' + (b.cy - dy) + ', ' + b.cx + ' ' + b.cy;
		}
		var p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
		p.setAttribute('d', d);
		p.setAttribute('class', 'hw-flow-line');
		p.setAttribute('data-link', link.id);
		p.style.stroke = link.color;
		svg.appendChild(p);
		state.linkEls[link.id] = p;
	});
	applyLinkStyles();
	applyTopologySelection();
}

function applyLinkStyles() {
	var live = state.live;
	if (!live) return;
	linkDefs(live).forEach(function(link) {
		var p = state.linkEls[link.id];
		if (!p) return;
		var rate = link.rate || 0;
		var frac = link.hot > 0 ? Math.min(1, rate / link.hot) : 0;
		var spd = (2.2 - 1.65 * frac).toFixed(2) + 's';
		p.style.setProperty('--hw-spd', spd);
		p.style.strokeWidth = (1.9 + 1.2 * frac).toFixed(1);
		p.style.opacity = rate > 0.001 ? '1' : '0.45';
		p.style.stroke = link.color;
	});
	applyTopologySelection();
}

function applyTopologySelection() {
	var sel = state.selectedNode;
	var nodes = document.querySelectorAll('.hwaccel-root .hw-node');
	nodes.forEach(function(n) {
		var id = n.getAttribute('data-node');
		n.classList.toggle('hw-node-sel', !!sel && id === sel);
		n.classList.toggle('hw-node-dim', !!sel && id !== sel && !isNeighbor(sel, id));
	});
	var svg = document.getElementById('hw-topo-svg');
	if (svg) {
		var paths = svg.querySelectorAll('.hw-flow-line');
		paths.forEach(function(p) {
			var id = p.getAttribute('data-link');
			var link = (state.live ? linkDefs(state.live) : []).filter(function(l) { return l.id === id; })[0];
			var hit = !sel || (link && (link.from === sel || link.to === sel));
			p.classList.toggle('hw-flow-dim', !!sel && !hit);
		});
	}
}

function isNeighbor(a, b) {
	var live = state.live || { wan: {}, lan: {}, wifi: {}, wg: {}, pfePps: 0, cpuPps: 0 };
	var links = linkDefs(live);
	return links.some(function(l) { return (l.from === a && l.to === b) || (l.from === b && l.to === a); });
}

function toggleNode(id) {
	state.selectedNode = state.selectedNode === id ? null : id;
	applyTopologySelection();
	if (state.metrics && state.live)
		updateTopology(state.metrics, state.live);
}

function setTrendMetric(metric) {
	state.trendMetric = metric;
	if (state.trendBtns) {
		Object.keys(state.trendBtns).forEach(function(k) {
			state.trendBtns[k].classList.toggle('hw-pill-on', k === metric);
		});
	}
	drawTrendChart();
}

function drawTrendChart() {
	var c = document.getElementById('hw-trend-canvas');
	if (!c) return;
	var rect = c.getBoundingClientRect();
	if (rect.width < 20 || rect.height < 20) return;
	var dpr = window.devicePixelRatio || 1;
	var w = Math.round(rect.width), h = Math.round(rect.height);
	if (c.width !== Math.round(w * dpr) || c.height !== Math.round(h * dpr)) {
		c.width = Math.round(w * dpr);
		c.height = Math.round(h * dpr);
	}
	var ctx = c.getContext('2d');
	if (!ctx) return;
	ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
	ctx.clearRect(0, 0, w, h);

	var root = document.getElementById('hwaccel-root');
	var cs = root ? getComputedStyle(root) : null;
	var fgMuted = cs ? (cs.getPropertyValue('--hw-muted') || '#64748b').trim() : '#64748b';
	var bdLow = cs ? (cs.getPropertyValue('--hw-bd-low') || '#e2e8f0').trim() : '#e2e8f0';
	var fg = cs ? (cs.getPropertyValue('--hw-fg') || '#0f172a').trim() : '#0f172a';

	var metric = state.trendMetric;
	var series = state.trend[metric] || [];
	var meta = {
		throughput: { label: 'WAN 吞吐', unit: 'Mbps', color: COLORS.blue, fixed: false },
		pps: { label: 'WAN 包速率', unit: 'Kpps', color: COLORS.green, fixed: false },
		ratio: { label: '硬件 NAPT 占比', unit: '%', color: COLORS.amber, fixed: true }
	}[metric] || { label: '', unit: '', color: COLORS.blue, fixed: false };

	var sub = document.getElementById('hw-trend-sub');
	var legend = document.getElementById('hw-trend-legend');
	var latest = series.length ? series[series.length - 1] : null;
	if (sub) {
		sub.textContent = '最近 ' + series.length + ' / 60 个采样点';
	}
	if (legend) {
		legend.innerHTML = '';
		legend.appendChild(E('span', {}, [
			E('span', { 'style': 'display:inline-block;width:8px;height:8px;border-radius:50%;background:' + meta.color + ';margin-right:5px' }),
			meta.label
		]));
		legend.appendChild(E('span', {}, [
			'当前 ', E('b', { 'style': 'color:' + fg }, [ latest === null ? '--' : latest.toFixed(metric == 'throughput' ? 2 : 1) + ' ' + meta.unit ]),
			' · 采样 ' + state.pollSec + 's'
		]));
	}

	var padL = 46, padR = 12, padT = 12, padB = 22;
	var plotW = w - padL - padR, plotH = h - padT - padB;
	if (plotW < 10 || plotH < 10) return;

	if (!series.length) {
		ctx.fillStyle = fgMuted;
		ctx.font = '12px system-ui, -apple-system, sans-serif';
		ctx.textAlign = 'center';
		ctx.textBaseline = 'middle';
		ctx.fillText('等待第一次采样差值…', padL + plotW / 2, padT + plotH / 2);
		return;
	}

	var yMin, yMax;
	if (metric == 'ratio') {
		var mn = Math.min.apply(null, series), mx = Math.max.apply(null, series);
		yMin = Math.max(0, Math.floor((mn - 3) / 5) * 5);
		yMax = Math.min(100, Math.ceil((mx + 3) / 5) * 5);
		if (yMax <= yMin) yMax = Math.min(100, yMin + 10);
	} else {
		yMin = 0;
		yMax = Math.max.apply(null, series);
		yMax = yMax > 0 ? yMax * 1.25 : 0.1;
		yMax = Math.max(yMax, 0.1);
	}

	// grid + y labels
	ctx.lineWidth = 1;
	ctx.font = '10px ui-monospace, SFMono-Regular, Menlo, Consolas, monospace';
	ctx.textAlign = 'right';
	ctx.textBaseline = 'middle';
	var span = yMax - yMin;
	for (var i = 0; i <= 4; i++) {
		var y = padT + plotH * i / 4;
		ctx.strokeStyle = bdLow;
		ctx.beginPath();
		ctx.moveTo(padL, y + 0.5);
		ctx.lineTo(padL + plotW, y + 0.5);
		ctx.stroke();
		var val = yMax - span * i / 4;
		var label;
		if (metric == 'ratio')
			label = val.toFixed(span < 10 ? 1 : 0) + '%';
		else
			label = span >= 100 ? val.toFixed(0) : span >= 10 ? val.toFixed(1) : span >= 1 ? val.toFixed(2) : val.toFixed(3);
		ctx.fillStyle = fgMuted;
		ctx.fillText(label, padL - 6, y);
	}

	// x labels
	var n = series.length;
	var stepX = n > 1 ? plotW / (n - 1) : 0;
	function px(idx) { return padL + (n > 1 ? idx * stepX : plotW); }
	function py(v) { return padT + plotH * (1 - (v - yMin) / (yMax - yMin)); }
	ctx.textBaseline = 'top';
	ctx.fillStyle = fgMuted;
	if (n > 1) {
		ctx.textAlign = 'left';
		ctx.fillText('-' + (n - 1) * state.pollSec + 's', padL, padT + plotH + 6);
	}
	ctx.textAlign = 'right';
	ctx.fillText('现在', padL + plotW, padT + plotH + 6);

	// fill
	var grad = ctx.createLinearGradient(0, padT, 0, padT + plotH);
	grad.addColorStop(0, metric == 'ratio' ? 'rgba(217,119,6,.22)' : metric == 'pps' ? 'rgba(22,163,74,.20)' : 'rgba(59,130,246,.22)');
	grad.addColorStop(1, 'rgba(0,0,0,0)');
	ctx.beginPath();
	for (var j = 0; j < n; j++) {
		var x = px(j), yv = py(series[j]);
		if (j === 0) ctx.moveTo(x, yv); else ctx.lineTo(x, yv);
	}
	ctx.lineTo(px(n - 1), padT + plotH);
	ctx.lineTo(px(0), padT + plotH);
	ctx.closePath();
	ctx.fillStyle = grad;
	ctx.fill();

	// line
	ctx.beginPath();
	for (var k = 0; k < n; k++) {
		var lx = px(k), ly = py(series[k]);
		if (k === 0) ctx.moveTo(lx, ly); else ctx.lineTo(lx, ly);
	}
	ctx.strokeStyle = meta.color;
	ctx.lineWidth = 2;
	ctx.lineJoin = 'round';
	ctx.lineCap = 'round';
	ctx.stroke();

	// last dot
	var lastX = px(n - 1), lastY = py(series[n - 1]);
	ctx.beginPath();
	ctx.arc(lastX, lastY, 3.2, 0, Math.PI * 2);
	ctx.fillStyle = meta.color;
	ctx.fill();
	ctx.strokeStyle = '#fff';
	ctx.lineWidth = 1.2;
	ctx.stroke();
}

function updateEngines(m) {
	var mod = (m && m.modules) || {};
	var fc = (m && m.flow_counts) || { hw_acc: 0, no_acc: 0 };
	var fs = (m && m.flow_stat) || { total: 0, alloc: 0, peak: 0 };
	var lsw = (m && m.lsw_ipv4) || { total: 0, alloc: 0, peak: 0 };
	var pfe = (m && m.pfe) || {};
	var ifc = pfe.ifc || {};
	var af = (m && m.acc_fail) || {};
	var all = (fc.hw_acc || 0) + (fc.no_acc || 0);
	var flowPct = all ? Math.min(100, fc.hw_acc * 100 / all) : 0;
	var tblPct = fs.total ? Math.min(100, fs.alloc * 100 / fs.total) : 0;
	var lswPct = lsw.total ? Math.min(100, lsw.alloc * 100 / lsw.total) : 0;
	var naptShare = ifc.rx_total > 0 ? Math.min(100, (ifc.ifc_napt || 0) * 100 / ifc.rx_total) : 0;
	var checkCnt = af.check_cnt || 0;
	var failCnt = (af.set_hw_fail || 0) + (af.l2_act_err || 0) + (af.l3_act_err || 0) + (af.l4_act_err || 0);
	var failPct = checkCnt > 0 ? Math.min(100, failCnt * 100 / checkCnt) : 0;

	function engBadge(key, on) {
		setBadge('hw-eng-' + key + '-badge', on ? 'ACTIVE' : 'OFF', on ? 'hw-badge-ok' : 'hw-badge-off');
	}
	function engSet(key, r1, r2, r3, barPct, barCls) {
		setText('hw-eng-' + key + '-r1', r1);
		setText('hw-eng-' + key + '-r2', r2);
		setText('hw-eng-' + key + '-r3', r3);
		var b = document.getElementById('hw-eng-' + key + '-bar');
		if (b) {
			var bp = Math.max(0, Math.min(100, barPct));
			b.style.width = bp.toFixed(1) + '%';
			b.style.minWidth = bp > 0 ? '3px' : '0';
			b.className = 'hw-bar-fill ' + barCls;
		}
	}

	engBadge('cfe', mod.lrn);
	engSet('cfe', fmtNum(fs.alloc) + ' / ' + fmtNum(fs.total), fmtNum(fs.peak) + ' · 占 ' + tblPct.toFixed(2) + '%',
		'lrn_num=' + ((m && m.lrn_num !== undefined && m.lrn_num !== null) ? m.lrn_num : '-'), tblPct,
		tblPct >= 80 ? 'hw-bar-err' : tblPct >= 50 ? 'hw-bar-warn' : 'hw-bar-ok');

	engBadge('l4', mod.lrn_l4);
	engSet('l4', '阈值 ' + ((m && m.lrn_pkt_num !== undefined && m.lrn_pkt_num !== null) ? m.lrn_pkt_num : '-') + ' 包',
		fmtNum(checkCnt) + ' 次',
		fmtNum(failCnt) + ' 次', failPct,
		failPct >= 20 ? 'hw-bar-err' : failPct >= 5 ? 'hw-bar-warn' : 'hw-bar-ok');

	engBadge('pfe', mod.pfe);
	engSet('pfe', naptShare.toFixed(1) + '%', fmtK(m && m.pfe && m.pfe.pa ? m.pfe.pa.rx_total : 0),
		fmtK(m && m.pfe && m.pfe.mcc ? m.pfe.mcc.cap_tocpu : 0), naptShare,
		naptShare >= 80 ? 'hw-bar-ok' : naptShare >= 50 ? 'hw-bar-warn' : 'hw-bar-idle');

	engBadge('dp', mod.dp);
	engSet('dp', fmtNum(lsw.alloc) + ' / ' + fmtNum(lsw.total), lswPct.toFixed(2) + '% · 峰 ' + fmtNum(lsw.peak),
		mod.dp ? '在线' : '未加载', lswPct, lswPct >= 80 ? 'hw-bar-err' : lswPct >= 50 ? 'hw-bar-warn' : 'hw-bar-pri');

	var modCount = (mod.lrn ? 1 : 0) + (mod.lrn_l4 ? 1 : 0) + (mod.pfe ? 1 : 0) + (mod.dp ? 1 : 0);
	setBadge('hw-eng-summary', modCount + ' / 4 模块已加载', modCount == 4 ? 'hw-badge-ok' : 'hw-badge-warn');
}

function updatePlatform(m) {
	var cpu = (m && m.cpufreq) || {};
	var th = (m && m.thermal) || {};
	var wifi = (m && m.wifitemp) || {};
	var libs = (m && m.libs) || [];
	var ex = (m && m.extras) || {};

	// CPU 频率
	if (cpu.available) {
		setText('hw-cpu-val', fmtFreqKhz(cpu.cur_khz));
		setBadge('hw-cpu-badge', cpu.governor || '未知策略', 'hw-badge-pri');
		var fq = (cpu.freqs || []).map(function(k) { return Math.round(k / 1000); }).join(' / ');
		setText('hw-cpu-sub', '可用 ' + (fq || '--') + ' MHz' + (cpu.driver ? ' · ' + cpu.driver : ''));
	} else {
		setText('hw-cpu-val', '未加载');
		setBadge('hw-cpu-badge', 'hi_cpufreq', 'hw-badge-off');
		setText('hw-cpu-sub', '缺少 hi_cpufreq 模块或 ko 未部署');
	}
	if (state.cpuRefs) {
		var refs = state.cpuRefs;
		if (!cpu.available) {
			if (state.cpuOptsKey !== 'na') {
				dom.content(refs.sel, [ E('option', { 'value': '' }, [ 'hi_cpufreq 未加载' ]) ]);
				state.cpuOptsKey = 'na';
			}
			refs.sel.disabled = true;
			refs.btn.disabled = true;
		} else {
			var freqs = cpu.freqs || [];
			var key = freqs.join(',');
			if (state.cpuOptsKey !== key) {
				dom.content(refs.sel, freqs.map(function(k) {
					return E('option', { 'value': String(k) }, [ fmtFreqKhz(k) ]);
				}));
				state.cpuOptsKey = key;
			}
			refs.sel.disabled = freqs.length === 0;
			refs.btn.disabled = freqs.length === 0;
			if (document.activeElement !== refs.sel && cpu.cur_khz != null && freqs.indexOf(+cpu.cur_khz) >= 0)
				refs.sel.value = String(cpu.cur_khz);
		}
	}

	// SoC 温度与降频冷却设备
	if (th.available && th.temp_mc != null) {
		var tc = th.temp_mc / 1000;
		setText('hw-temp-val', tc.toFixed(1) + ' °C');
		setBadge('hw-temp-badge', tc >= 105 ? '过热' : tc >= 85 ? '偏热' : '正常',
			tc >= 105 ? 'hw-badge-err' : tc >= 85 ? 'hw-badge-warn' : 'hw-badge-ok');
		var parts = [];
		if (th.trip_passive_mc != null) parts.push('被动 ' + Math.round(th.trip_passive_mc / 1000) + '°C');
		if (th.trip_critical_mc != null) parts.push('临界 ' + Math.round(th.trip_critical_mc / 1000) + '°C');
		if (th.cooling) {
			parts.push((th.cooling.type || 'cooling') + ' ' +
				(th.cooling.cur != null ? th.cooling.cur : '-') + '/' +
				(th.cooling.max != null ? th.cooling.max : '-'));
		}
		setText('hw-temp-sub', parts.join(' · ') || 'thermal_zone0');
	} else {
		setText('hw-temp-val', '未加载');
		setBadge('hw-temp-badge', 'hi_tvsensor', 'hw-badge-off');
		setText('hw-temp-sub', '缺少 hi_tvsensor / hi_knet_cdev 模块或 ko 未部署');
	}

	// WiFi 2.4G / 5G 温度（hi5622v100_wifi 私有 ioctl）
	var w24 = wifi.band24;
	var w5 = wifi.band5;
	if (w24 != null || w5 != null) {
		var wvals = [];
		if (w24 != null) wvals.push(w24);
		if (w5 != null) wvals.push(w5);
		var wmax = Math.max.apply(null, wvals);
		setText('hw-wifi-val', wvals.join(' / ') + ' °C');
		setBadge('hw-wifi-badge', wmax >= 105 ? '过热' : wmax >= 85 ? '偏热' : '正常',
			wmax >= 105 ? 'hw-badge-err' : wmax >= 85 ? 'hw-badge-warn' : 'hw-badge-ok');
		var wsub = [];
		wsub.push('2.4G ' + (w24 != null ? w24 + '°C' : '--'));
		wsub.push('5G ' + (w5 != null ? w5 + '°C' : '--'));
		setText('hw-wifi-sub', wsub.join(' · ') + ' · iwpriv get_temp');
	} else {
		setText('hw-wifi-val', '未加载');
		setBadge('hw-wifi-badge', '--', 'hw-badge-off');
		setText('hw-wifi-sub', '未检测到 vap0/vap8 温度（WiFi 驱动未启动或接口不存在）');
	}

	// CFE 加速库列表
	var libNames = libs.map(function(x) { return x && x.name ? x.name : ''; }).filter(function(x) { return x; });
	setText('hw-libs-val', libs.length + ' 个');
	setBadge('hw-libs-badge', libs.length ? '已注册' : '未注册', libs.length ? 'hw-badge-ok' : 'hw-badge-off');
	setText('hw-libs-sub', libNames.length ? libNames.join(' · ') : '未读取到 /proc/hsan/cfe/lrn/dump_lib');

	// 原厂扩展能力胶囊
	if (ex.l3) setBadge('hw-ext-l3', 'L3 在线 · 检查 ' + fmtNum(ex.l3_check || 0), 'hw-badge-ok');
	else setBadge('hw-ext-l3', 'L3 未加载', 'hw-badge-off');
	if (ex.mc) setBadge('hw-ext-mc', '组播' + (ex.mc_enable == 1 ? '已启用' : '已加载') + ' · 检查 ' + fmtNum(ex.mc_check || 0), ex.mc_enable == 1 ? 'hw-badge-ok' : 'hw-badge-warn');
	else setBadge('hw-ext-mc', '组播未加载', 'hw-badge-off');
	if (ex.vxlan) {
		var vt = ex.vxlan_tnl || { total: 0, alloc: 0 };
		setBadge('hw-ext-vxlan', 'VXLAN 在线 · 隧道 ' + fmtNum(vt.alloc) + '/' + fmtNum(vt.total), 'hw-badge-ok');
	} else setBadge('hw-ext-vxlan', 'VXLAN 未加载', 'hw-badge-off');
	if (ex.hslink) setBadge('hw-ext-hslink', 'HSLINK 在线 · 周期 ' + (ex.hslink_period != null ? ex.hslink_period + 's' : '--'), 'hw-badge-ok');
	else setBadge('hw-ext-hslink', 'HSLINK 未加载', 'hw-badge-off');

	var platSummary = [];
	if (cpu.available) platSummary.push(fmtFreqKhz(cpu.cur_khz));
	if (th.available && th.temp_mc != null) platSummary.push((th.temp_mc / 1000).toFixed(1) + '°C');
	var maxHot = th.temp_mc != null ? th.temp_mc / 1000 : -999;
	if (wifi.band24 != null) maxHot = Math.max(maxHot, wifi.band24);
	if (wifi.band5 != null) maxHot = Math.max(maxHot, wifi.band5);
	if (platSummary.length)
		setBadge('hw-plat-summary', platSummary.join(' · '), maxHot >= 85 ? 'hw-badge-warn' : 'hw-badge-ok');
	else
		setBadge('hw-plat-summary', '扩展模块未加载', 'hw-badge-off');
}

function applyCpu() {
	var refs = state.cpuRefs;
	if (!refs || !refs.sel || !refs.sel.value) return;
	var freq = refs.sel.value;
	refs.btn.disabled = true;
	return callSetCpu(freq).then(function(res) {
		if (!res || !res.ok)
			throw new Error(res && res.error ? res.error : '设置失败');
		ui.addNotification(null, E('p', [ 'CPU 频点已设为 ' + fmtFreqKhz(res.freq_khz) ]), 'info');
		return refresh();
	}).catch(function(e) {
		ui.addNotification(null, E('p', [ '设置 CPU 频点失败：' + (e && e.message ? e.message : String(e)) ]), 'error');
	}).then(function() {
		if (refs.btn) refs.btn.disabled = false;
	});
}

function updateControls(m) {
	if (!state.ctrlRefs) return;
	var en = m && m.enable == 1;
	var age = m && m.age_en == 1;
	var c = state.ctrlRefs;
	if (document.activeElement !== c.en) c.en.checked = en;
	if (document.activeElement !== c.age) c.age.checked = age;
	var thr = (m && m.lrn_pkt_num !== undefined && m.lrn_pkt_num !== null) ? String(m.lrn_pkt_num) : '';
	if (document.activeElement !== c.thr && c.thr.value !== thr)
		c.thr.value = thr;
	setBadge('hw-ctrl-en-badge', en ? '加速已开启' : '加速已关闭', en ? 'hw-badge-ok' : 'hw-badge-off');
	setBadge('hw-ctrl-age-badge', age ? '老化已开启' : '老化已关闭', age ? 'hw-badge-ok' : 'hw-badge-off');
	var root = document.getElementById('hwaccel-root');
	if (root) root.classList.toggle('hw-paused', state.paused);
}

function updateFailures(m) {
	var af = (m && m.acc_fail) || {};
	var nonzero = 0;
	var totalSkip = 0;
	FAIL_META.forEach(function(meta) {
		var key = meta[0];
		var e = state.failEls[key];
		if (!e) return;
		var v = (key in af && af[key] !== null && af[key] !== undefined) ? +af[key] : 0;
		e.val.textContent = fmtNum(v);
		nonzero += v > 0 ? 1 : 0;
		if (v > 0) totalSkip += v;
		e.root.className = 'hw-fail ' + (v <= 0 ? 'hw-fail-zero' : v >= 1000 ? 'hw-fail-hot hw-fail-nonzero' : 'hw-fail-nonzero');
	});
	setBadge('hw-fail-summary', nonzero + ' 项非零 · 合计 ' + fmtNum(totalSkip), nonzero > 4 ? 'hw-badge-warn' : 'hw-badge-off');
}

function flowFamily(f) {
	return (String(f.sip || '').indexOf(':') >= 0 || String(f.dip || '').indexOf(':') >= 0) ? 'ipv6' : 'ipv4';
}

function updateFlowPills() {
	if (!state.flowFilterBtns) return;
	state.flowFilterBtns.forEach(function(b) {
		b.classList.toggle('hw-pill-on', b.getAttribute('data-filter') === state.flowFilter);
	});
}

function filteredFlows() {
	var list = state.flows.slice();
	var q = state.flowQuery;
	var proto = state.flowProto;
	var filter = state.flowFilter;
	list = list.filter(function(f) {
		if (filter == 'hw' && f.status != 'hw_acc') return false;
		if (filter == 'sw' && f.status == 'hw_acc') return false;
		if (proto == 'ipv4' && flowFamily(f) != 'ipv4') return false;
		if (proto == 'ipv6' && flowFamily(f) != 'ipv6') return false;
		if (proto == 'tcp' && String(f.proto) != '6') return false;
		if (proto == 'udp' && String(f.proto) != '17') return false;
		if (q) {
			var hay = [f.sip, f.dip, f.sport, f.dport, f.flow_id, f.igr_dev, f.egr_dev, f.lib, f.status, f.proto].join(' ').toLowerCase();
			if (hay.indexOf(q) < 0) return false;
		}
		return true;
	});
	if (state.flowSort == 'rate') {
		list.sort(function(a, b) { return (b.rate || 0) - (a.rate || 0) || (b.pkt_cnt || 0) - (a.pkt_cnt || 0); });
	} else if (state.flowSort == 'pkts') {
		list.sort(function(a, b) { return (b.pkt_cnt || 0) - (a.pkt_cnt || 0); });
	} else {
		list.sort(function(a, b) {
			var sa = a.status == 'hw_acc' ? 0 : 1, sb = b.status == 'hw_acc' ? 0 : 1;
			return sa - sb || (b.rate || 0) - (a.rate || 0);
		});
	}
	return list;
}

function buildFlowRow(f) {
	var isHw = f.status == 'hw_acc';
	var proto = PROTO[String(f.proto)] || (f.proto ? '协议 ' + f.proto : '-');
	var fam = flowFamily(f) == 'ipv6' ? 'IPv6' : 'IPv4';
	var statusCell = E('span', { 'class': 'hw-badge ' + (isHw ? 'hw-badge-ok' : 'hw-badge-off') },
		[ E('span', { 'class': 'hw-dot' }), isHw ? '硬件加速' : '未加速' ]);
	return E('tr', {}, [
		E('td', {}, [ statusCell ]),
		E('td', { 'class': 'hw-mono' }, [ proto + ' · ' + fam ]),
		E('td', {}, [ E('code', { 'class': 'hw-mono hw-flow-addr', 'title': endpoint(f.sip, f.sport) }, [ endpoint(f.sip, f.sport) ]) ]),
		E('td', {}, [ E('code', { 'class': 'hw-mono hw-flow-addr', 'title': endpoint(f.dip, f.dport) }, [ endpoint(f.dip, f.dport) ]) ]),
		E('td', { 'class': 'hw-mono' }, [
			E('div', { 'class': 'hw-flow-path' }, [
				E('span', {}, [ (f.igr_dev || '-') + ' → ' + (f.egr_dev || '-') ]),
				E('small', {}, [ (f.dir || '-') + ' · ' + (f.lib || '-') ])
			])
		]),
		E('td', { 'class': 'hw-num-col' }, [ fmtNum(f.pkt_cnt) ]),
		E('td', { 'class': 'hw-num-col hw-mono' }, [ f.rate ? fmtPpsShort(f.rate) + '/s' : '--' ]),
		E('td', { 'class': 'hw-mono' }, [ f.flow_id || '-' ])
	]);
}

function renderFlowTable() {
	var body = document.getElementById('hw-flow-body');
	if (!body) return;
	var list = filteredFlows();
	var fc = state.flowCounts || { hw_acc: 0, no_acc: 0 };
	var all = (fc.hw_acc || 0) + (fc.no_acc || 0);
	setText('hw-flow-title', '硬件流明细（' + fmtNum(fc.hw_acc) + ' 硬件 / ' + fmtNum(fc.no_acc) + ' 未加速）');
	setText('hw-flow-sub', 'CFE 学习流表共 ' + fmtNum(state.flowsTotal) + ' 条 · 最多展示 300 条 · 单流包速率为相邻两次采样差');
	while (body.firstChild) body.removeChild(body.firstChild);
	if (!list.length) {
		body.appendChild(E('tr', {}, [
			E('td', { 'colspan': '8' }, [ E('div', { 'class': 'hw-empty' }, [ '没有符合筛选条件的流' ]) ])
		]));
	} else {
		list.forEach(function(f) { body.appendChild(buildFlowRow(f)); });
	}
	setText('hw-flow-foot', '显示 ' + list.length + ' / 共 ' + fmtNum(state.flowsTotal) + ' 条 · 总流 ' + fmtNum(all) +
		' · 每 ' + state.pollSec + 's 刷新 · 筛选：' + (state.flowFilter == 'all' ? '全部' : state.flowFilter == 'hw' ? '硬件加速' : '未加速'));
}

function updateFlows(data) {
	if (!data || !data.available) {
		state.flows = [];
		state.flowsTotal = 0;
		state.flowCounts = { hw_acc: 0, no_acc: 0 };
		renderFlowTable();
		return;
	}
	var now = Date.now();
	var prev = state.flowSnap;
	var prevTime = state.flowSnapTime;
	var dt = prevTime ? (now - prevTime) / 1000 : 0;
	var snap = {};
	var flows = data.flows || [];
	flows.forEach(function(f) {
		var id = String(f.flow_id || f.id || '');
		var p = prev ? prev[id] : undefined;
		f.rate = 0;
		if (dt > 0 && p !== undefined) {
			var d = f.pkt_cnt - p;
			if (d > 0) f.rate = d / dt;
		}
		snap[id] = f.pkt_cnt;
	});
	state.flows = flows;
	state.flowsTotal = data.flows_total || flows.length;
	state.flowCounts = data.flow_counts || { hw_acc: 0, no_acc: 0 };
	state.flowSnap = snap;
	state.flowSnapTime = now;
	renderFlowTable();
}

function setPollSec(sec) {
	state.pollSec = sec;
	if (state.pillEls) {
		Object.keys(state.pillEls).forEach(function(k) {
			state.pillEls[k].classList.toggle('hw-pill-on', +k === sec);
		});
	}
	if (state.metrics) updateToolbar(state.metrics, new Date());
	restartPoll();
}

function togglePause() {
	state.paused = !state.paused;
	var root = document.getElementById('hwaccel-root');
	if (root) root.classList.toggle('hw-paused', state.paused);
	if (state.pauseBtn) state.pauseBtn.textContent = state.paused ? '▶ 继续' : '暂停';
	if (state.metrics) updateToolbar(state.metrics, new Date());
	if (state.paused) {
		if (state.timer) { clearTimeout(state.timer); state.timer = null; }
	} else {
		manualRefresh();
	}
}

function manualRefresh() {
	refresh().then(function() { restartPoll(); }, function() { restartPoll(); });
}

function restartPoll() {
	if (state.timer) { clearTimeout(state.timer); state.timer = null; }
	if (!state.started || state.paused) return;
	state.timer = setTimeout(tick, state.pollSec * 1000);
}

function tick() {
	if (!state.started || state.paused) return;
	if (document.hidden || !document.getElementById('hwaccel-root')) {
		state.timer = setTimeout(tick, 1500);
		return;
	}
	refresh().then(function() { restartPoll(); }, function() { restartPoll(); });
}

function refreshLive() {
	var t0 = Date.now();
	return Promise.all([ callGetMetrics(), callGetFlows() ]).then(function(res) {
		var m = res[0];
		var f = res[1];
		var ts = new Date();
		var body = document.getElementById('hwaccel-body');
		if (!m || !m.available) {
			state.live = null;
			if (body) {
				dom.content(body, E('div', { 'class': 'hwaccel-root' }, [
					E('div', { 'class': 'hw-unavailable' }, [
						E('h3', { 'style': 'margin-top:0' }, [ '没有检测到硬件加速接口' ]),
						E('p', {}, [ '本机没有 /proc/hsan/cfe/lrn/enable，本页面只适用于 RAX3000H（海思 Hi5622 平台，原厂内核模块 hi_kcfe_lrn / hi_lsw_pfe）。' ])
					])
				]));
			}
			return;
		}
		var live = computeLive(m);
		state.live = live;
		state.metrics = m;
		state.prevMetrics = m;
		state.prevTime = t0;
		pushTrend(live);
		updateToolbar(m, ts);
		updateKpis(m, live);
		updatePlatform(m);
		updatePorts(m, live);
		updateTopology(m, live);
		updateEngines(m);
		updateControls(m);
		updateFailures(m);
		applyLinkStyles();
		drawTrendChart();
		updateFlows(f);
	}, function(err) {
		var sub = document.getElementById('hw-tb-sub');
		if (sub) sub.textContent = '读取失败：' + (err && err.message ? err.message : String(err));
		if (!state.metrics) {
			var body = document.getElementById('hwaccel-body');
			if (body) {
				dom.content(body, E('div', { 'class': 'hwaccel-root' }, [
					E('div', { 'class': 'hw-unavailable' }, [ '读取硬件加速状态失败：' + (err && err.message ? err.message : String(err)) ])
				]));
			}
		}
		throw err;
	});
}

function refresh() {
	return refreshLive();
}

function applyConfig(patch) {
	var s = state.metrics || {};
	var en = ('enable' in patch) ? patch.enable : s.enable;
	var age = ('age_en' in patch) ? patch.age_en : s.age_en;
	var thr = ('lrn_pkt_num' in patch) ? patch.lrn_pkt_num : s.lrn_pkt_num;
	return callSetConfig('' + (en ?? ''), '' + (age ?? ''), '' + (thr ?? '')).then(function(res) {
		if (!res || !res.ok)
			throw new Error(res && res.error ? res.error : '保存失败');
		ui.addNotification(null, E('p', [ '已保存：' + ((res.updated || []).join(', ') || '无变化') ]), 'info');
		refresh();
	}).catch(function(e) {
		ui.addNotification(null, E('p', [ '保存失败：' + (e && e.message ? e.message : String(e)) ]), 'error');
	});
}

function handleFlush() {
	if (!window.confirm('确定清空硬件加速流表？已有连接会短暂回落软件转发并自动重新学习，连接不会中断。'))
		return;
	return callFlush().then(function(res) {
		if (!res || !res.ok)
			throw new Error(res && res.error ? res.error : '清空失败');
		ui.addNotification(null, E('p', [ '已清空硬件加速流表，后续流量会自动重新学习。' ]), 'info');
		refresh();
	}).catch(function(e) {
		ui.addNotification(null, E('p', [ '清空失败：' + (e && e.message ? e.message : String(e)) ]), 'error');
	});
}

function handleClearFail() {
	return callClearFail().then(function(res) {
		if (!res || !res.ok)
			throw new Error(res && res.error ? res.error : '清零失败');
		ui.addNotification(null, E('p', [ '已清零失败计数。' ]), 'info');
		refresh();
	}).catch(function(e) {
		ui.addNotification(null, E('p', [ '清零失败：' + (e && e.message ? e.message : String(e)) ]), 'error');
	});
}

function bindGlobalEvents() {
	if (!state.visBound) {
		state.visBound = true;
		document.addEventListener('visibilitychange', function() {
			if (!state.started || state.paused) return;
			if (!document.hidden && document.getElementById('hwaccel-root')) {
				manualRefresh();
			}
		});
	}
	if (!state.resizeBound) {
		state.resizeBound = true;
		var rt = null;
		window.addEventListener('resize', function() {
			clearTimeout(rt);
			rt = setTimeout(function() {
				drawTopologyGeometry();
				drawTrendChart();
			}, 180);
		});
	}
}

return view.extend({
	render: function() {
		state.started = true;
		state.prevMetrics = null;
		state.prevTime = 0;
		state.flowSnap = null;
		state.flowSnapTime = 0;
		state.trend = { throughput: [], pps: [], ratio: [] };
		state.selectedNode = null;
		state.portKey = '';
		state.portEls = {};
		state.failEls = {};
		state.cpuOptsKey = '';
		bindGlobalEvents();

		var root = buildRoot();
		var page = E('div', { 'class': 'cbi-map hwaccel-page' }, [
			E('style', { 'type': 'text/css' }, viewCSS),
			E('div', { 'id': 'hwaccel-body' }, [ root ])
		]);

		requestAnimationFrame(function() {
			drawTopologyGeometry();
			refresh().then(function() {
				requestAnimationFrame(function() {
					drawTopologyGeometry();
					drawTrendChart();
				});
				if (state.started && !state.timer) restartPoll();
			}, function() {
				restartPoll();
			});
		});

		return page;
	},

	remove: function() {
		state.started = false;
		if (state.timer) { clearTimeout(state.timer); state.timer = null; }
	}
});
