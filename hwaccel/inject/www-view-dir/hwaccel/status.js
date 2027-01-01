'use strict';
'require view';
'require rpc';
'require poll';
'require dom';
'require ui';

var callGetStatus = rpc.declare({
	object: 'luci.hwaccel',
	method: 'getStatus'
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

function fmtNum(n) {
	if (n === null || n === undefined || n === '')
		return '-';
	var s = String(n);
	return s.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

function endpoint(ip, port) {
	if (!ip && !port)
		return '-';
	var h = String(ip || '');
	if (h.indexOf(':') >= 0 && h.charAt(0) != '[')
		h = '[' + h + ']';
	return h + (port ? ':' + port : '');
}

function yesNo(v) {
	return v ? '是' : '否';
}

function badge(text, color) {
	return E('span', {
		'style': 'display:inline-block;padding:1px 6px;border-radius:3px;font-size:90%;font-weight:600;color:#fff;background:' + color
	}, [ text ]);
}

function kvTable(rows) {
	return E('table', { 'class': 'table' }, rows.map(function(r) {
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td', 'style': 'width:52%;white-space:normal' }, [ r[0] ]),
			E('td', { 'class': 'td', 'style': 'white-space:normal' }, [ r[1] ])
		]);
	}));
}

function renderUnavailable(st) {
	return E('div', { 'class': 'cbi-section' }, [
		E('p', [ '本机没有检测到海思硬件加速接口（/proc/hsan/cfe/lrn/enable）。' ]),
		E('p', { 'class': 'cbi-value-description' }, [
			'本页面只适用于 RAX3000H（海思 Hi5622 平台，原厂内核模块 hi_kcfe_lrn / hi_lsw_pfe）。'
		])
	]);
}

function renderControls(st, self) {
	var enabled = (st.enable == 1);
	var aged = (st.age_en == 1);

	var chkEnable = E('input', {
		'type': 'checkbox',
		'id': 'hwaccel-enable',
		'checked': enabled ? 'checked' : null,
		'change': function(ev) {
			self.applyConfig({ enable: ev.target.checked ? 1 : 0 });
		}
	});

	var chkAge = E('input', {
		'type': 'checkbox',
		'id': 'hwaccel-age',
		'checked': aged ? 'checked' : null,
		'change': function(ev) {
			self.applyConfig({ age_en: ev.target.checked ? 1 : 0 });
		}
	});

	var inpThr = E('input', {
		'type': 'text',
		'id': 'hwaccel-pktnum',
		'class': 'cbi-input-text',
		'style': 'width:6em',
		'value': (st.lrn_pkt_num != null) ? String(st.lrn_pkt_num) : '5'
	});

	var btnThr = E('button', {
		'class': 'btn cbi-button cbi-button-apply',
		'click': function() {
			var v = +inpThr.value;
			if (!(v >= 1 && v <= 65535) || v != Math.floor(v)) {
				ui.addNotification(null, E('p', [ '学习包数阈值需为 1–65535 的整数' ]), 'error');
				return;
			}
			self.applyConfig({ lrn_pkt_num: v });
		}
	}, [ '保存阈值' ]);

	return E('div', { 'class': 'cbi-section' }, [
		E('h3', [ '加速设置' ]),
		E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td', 'style': 'width:52%' }, [
					E('label', { 'for': 'hwaccel-enable' }, [ '启用硬件加速（CFE 流学习）' ]),
					E('div', { 'class': 'cbi-value-description' }, [
						'总开关 /proc/hsan/cfe/lrn/enable。关闭后新连接全部走 CPU 软件转发。'
					])
				]),
				E('td', { 'class': 'td' }, [ chkEnable, ' ', badge(enabled ? '已开启' : '已关闭', enabled ? '#2e7d32' : '#9e9e9e') ])
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, [
					E('label', { 'for': 'hwaccel-age' }, [ '启用流表老化（age_en）' ]),
					E('div', { 'class': 'cbi-value-description' }, [
						'关闭后已学习的加速流不会自动老化回收。'
					])
				]),
				E('td', { 'class': 'td' }, [ chkAge, ' ', badge(aged ? '已开启' : '已关闭', aged ? '#2e7d32' : '#9e9e9e') ])
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, [
					'学习包数阈值（lrn_pkt_num）',
					E('div', { 'class': 'cbi-value-description' }, [
						'一条新连接至少经过多少个数据包后才下发硬件加速，默认 5。调大更保守，调小加速更快。'
					])
				]),
				E('td', { 'class': 'td' }, [ inpThr, ' ', btnThr ])
			])
		]),
		E('div', { 'style': 'margin-top:1em' }, [
			E('button', {
				'class': 'btn cbi-button cbi-button-action',
				'click': function() { self.handleFlush(); }
			}, [ '清空硬件加速流表' ]),
			' ',
			E('button', {
				'class': 'btn cbi-button cbi-button-neutral',
				'click': function() { self.handleClearFail(); }
			}, [ '清零失败计数' ]),
			' ',
			E('button', {
				'class': 'btn cbi-button cbi-button-neutral',
				'click': function() { self.refresh(); }
			}, [ '刷新' ])
		])
	]);
}

function renderStats(st) {
	var mod = st.modules || {};
	var pfe = st.pfe || {};
	var pa = pfe.pa || {};
	var ifc = pfe.ifc || {};
	var napt = pfe.napt || {};
	var mcc = pfe.mcc || {};
	var pe = pfe.pe || {};
	var fc = st.flow_counts || { hw_acc: 0, no_acc: 0 };
	var fs = st.flow_stat || { total: 0, alloc: 0, peak: 0 };
	var lsw = st.lsw_ipv4 || { total: 0, alloc: 0, peak: 0 };
	var all = (fc.hw_acc || 0) + (fc.no_acc || 0);
	var pct = all ? Math.round(fc.hw_acc * 1000 / all) / 10 : 0;

	var modText = [
		( mod.lrn ? 'hi_kcfe_lrn ✓' : 'hi_kcfe_lrn ✗' ),
		( mod.lrn_l4 ? 'hi_kcfe_lrn_l4 ✓' : 'hi_kcfe_lrn_l4 ✗' ),
		( mod.pfe ? 'hi_lsw_pfe ✓' : 'hi_lsw_pfe ✗' ),
		( mod.dp ? 'hi_lsw_dp ✓' : 'hi_lsw_dp ✗' )
	].join('　');

	var rows = [
		[ '内核模块', modText ],
		[ '当前学习流表', fmtNum(fc.hw_acc) + ' 条硬件加速 / ' + fmtNum(fc.no_acc) + ' 条未加速（共 ' + fmtNum(all) + ' 条，加速率 ' + pct + '%）' ],
		[ 'CFE 学习表容量', '已用 ' + fmtNum(fs.alloc) + ' / ' + fmtNum(fs.total) + '，峰值 ' + fmtNum(fs.peak) ],
		[ 'LSW 硬件 IPv4 流表', '已用 ' + fmtNum(lsw.alloc) + ' / ' + fmtNum(lsw.total) + '，峰值 ' + fmtNum(lsw.peak) ],
		[ 'PFE 收/发包总数', '%s / %s'.format(fmtNum(pa.rx_total), fmtNum(pe.tx_total)) ],
		[ 'PFE 硬件 NAPT 命中（ifc_napt）', fmtNum(ifc.ifc_napt) ],
		[ '硬件 NAPT 实际处理（rx_napt）', fmtNum(napt.rx_napt) ],
		[ 'NAPT 上行匹配（up_match）', fmtNum(napt.up_match) ],
		[ 'NAPT 上送 CPU（up_tocpu）', fmtNum(napt.up_tocpu) ],
		[ '上送 CPU 总数（cap_tocpu）', fmtNum(mcc.cap_tocpu) ],
		[ 'CPU 旁路发送（cpu_spec_send）', fmtNum(pa.cpu_spec_send) ],
		[ 'IP 分片数（ipfrag）', fmtNum(pa.ipfrag) ],
		[ '内核参数 lrn_num', (st.lrn_num !== null && st.lrn_num !== undefined) ? fmtNum(st.lrn_num) : '-' ]
	];

	return E('div', { 'class': 'cbi-section' }, [
		E('h3', [ '运行状态' ]),
		kvTable(rows)
	]);
}

function renderFail(st) {
	var af = st.acc_fail || {};
	var rows = FAIL_META.map(function(item) {
		var key = item[0], label = item[1], desc = item[2];
		var v = (key in af) ? af[key] : null;
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, [ label, ' ', E('code', [ key ]) ]),
			E('td', { 'class': 'td', 'style': 'white-space:normal' }, [ desc ]),
			E('td', { 'class': 'td', 'style': 'text-align:right' }, [ fmtNum(v) ])
		]);
	});

	return E('div', { 'class': 'cbi-section' }, [
		E('h3', [ '未进入硬件加速的原因统计' ]),
		E('p', { 'class': 'cbi-value-description' }, [
			'来自 /proc/hsan/cfe/l4/acc_fail_dump。TCP SYN/RST/FIN 属握手控制包，不进入硬件加速是正常现象。'
		]),
		E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, [ '计数项' ]),
				E('th', { 'class': 'th' }, [ '说明' ]),
				E('th', { 'class': 'th', 'style': 'text-align:right' }, [ '次数' ])
			])
		].concat(rows))
	]);
}

function renderFlows(st) {
	var flows = st.flows || [];

	var head = E('tr', { 'class': 'tr table-titles' }, [
		E('th', { 'class': 'th' }, [ '状态' ]),
		E('th', { 'class': 'th' }, [ '协议' ]),
		E('th', { 'class': 'th' }, [ '源地址:端口' ]),
		E('th', { 'class': 'th' }, [ '目标地址:端口' ]),
		E('th', { 'class': 'th' }, [ '接口（入→出）' ]),
		E('th', { 'class': 'th' }, [ '方向' ]),
		E('th', { 'class': 'th' }, [ '匹配库' ]),
		E('th', { 'class': 'th', 'style': 'text-align:right' }, [ '包数' ]),
		E('th', { 'class': 'th' }, [ 'flow_id' ])
	]);

	var rows = flows.map(function(f) {
		var isHw = (f.status == 'hw_acc');
		var proto = PROTO[String(f.proto)] || (f.proto ? '协议 ' + f.proto : '-');
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, [ badge(isHw ? '硬件加速' : '未加速', isHw ? '#2e7d32' : '#9e9e9e') ]),
			E('td', { 'class': 'td' }, [ proto ]),
			E('td', { 'class': 'td' }, [ E('code', [ endpoint(f.sip, f.sport) ]) ]),
			E('td', { 'class': 'td' }, [ E('code', [ endpoint(f.dip, f.dport) ]) ]),
			E('td', { 'class': 'td' }, [ (f.igr_dev || '-') + ' → ' + (f.egr_dev || '-') ]),
			E('td', { 'class': 'td' }, [ f.dir || '-' ]),
			E('td', { 'class': 'td' }, [ f.lib || '-' ]),
			E('td', { 'class': 'td', 'style': 'text-align:right' }, [ fmtNum(f.pkt_cnt) ]),
			E('td', { 'class': 'td' }, [ E('code', [ f.flow_id || '-' ]) ])
		]);
	});

	var total = st.flows_total || flows.length;
	var title = '流表明细（显示 ' + flows.length + ' / 共 ' + total + ' 条）';

	var body;
	if (!flows.length)
		body = E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td', 'colspan': 9, 'style': 'text-align:center' }, [ E('em', [ '当前没有流表条目' ]) ])
		]);
	else
		body = rows;

	return E('div', { 'class': 'cbi-section' }, [
		E('h3', [ title ]),
		E('div', { 'style': 'max-height:460px;overflow:auto' }, [
			E('table', { 'class': 'table' }, [ head ].concat(body))
		])
	]);
}

return view.extend({
	status: null,

	refresh: function() {
		return callGetStatus().then(L.bind(function(st) {
			this.status = st || { available: false };
			var body = document.getElementById('hwaccel-body');
			if (!body)
				return;

			if (!this.status.available) {
				dom.content(body, renderUnavailable(this.status));
				return;
			}

			dom.content(body, E('div', {}, [
				renderControls(this.status, this),
				renderStats(this.status),
				renderFail(this.status),
				renderFlows(this.status)
			]));
		}, this)).catch(L.bind(function(err) {
			var body = document.getElementById('hwaccel-body');
			if (body)
				dom.content(body, E('div', { 'class': 'alert-message warning' }, [
					'读取硬件加速状态失败：' + (err?.message || String(err))
				]));
		}, this));
	},

	applyConfig: function(patch) {
		var s = this.status || {};
		var en = ('enable' in patch) ? patch.enable : s.enable;
		var age = ('age_en' in patch) ? patch.age_en : s.age_en;
		var thr = ('lrn_pkt_num' in patch) ? patch.lrn_pkt_num : s.lrn_pkt_num;

		// rpcd ucode 的 args 声明为字符串，这里统一转成字符串传参
		return callSetConfig('' + (en ?? ''), '' + (age ?? ''), '' + (thr ?? '')).then(L.bind(function(res) {
			if (!res || !res.ok)
				throw new Error(res?.error || '保存失败');
			ui.addNotification(null, E('p', [ '已保存：' + ((res.updated || []).join(', ') || '无变化') ]), 'info');
			return this.refresh();
		}, this)).catch(function(e) {
			ui.addNotification(null, E('p', [ '保存失败：' + (e?.message || String(e)) ]), 'error');
		});
	},

	handleFlush: function() {
		if (!window.confirm('确定清空硬件加速流表？已有连接会短暂回落软件转发并自动重新学习，连接不会中断。'))
			return;
		return callFlush().then(L.bind(function(res) {
			if (!res || !res.ok)
				throw new Error(res?.error || '清空失败');
			ui.addNotification(null, E('p', [ '已清空硬件加速流表，后续流量会自动重新学习。' ]), 'info');
			return this.refresh();
		}, this)).catch(function(e) {
			ui.addNotification(null, E('p', [ '清空失败：' + (e?.message || String(e)) ]), 'error');
		});
	},

	handleClearFail: function() {
		return callClearFail().then(L.bind(function(res) {
			if (!res || !res.ok)
				throw new Error(res?.error || '清零失败');
			ui.addNotification(null, E('p', [ '已清零失败计数。' ]), 'info');
			return this.refresh();
		}, this)).catch(function(e) {
			ui.addNotification(null, E('p', [ '清零失败：' + (e?.message || String(e)) ]), 'error');
		});
	},

	render: function() {
		poll.add(L.bind(function() {
			return this.refresh();
		}, this), 5);

		this.refresh();

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', [ '硬件加速' ]),
			E('div', { 'class': 'cbi-map-descr' }, [
				'海思 Hi5622 原厂 CFE/LSW PFE 硬件转发引擎状态与控制。数据来自 /proc/hsan 接口，不依赖原厂用户态程序。'
			]),
			E('div', { 'id': 'hwaccel-body' }, [
				E('p', { 'class': 'center', 'style': 'margin-top:3em' }, [ E('em', [ '正在读取…' ]) ])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
