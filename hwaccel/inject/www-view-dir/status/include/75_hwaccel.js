'use strict';
'require baseclass';
'require rpc';

var callGetStatus = rpc.declare({
	object: 'luci.hwaccel',
	method: 'getStatus'
});

function fmt(n) {
	if (n === null || n === undefined || n === '')
		return '-';
	return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

return baseclass.extend({
	title: '硬件加速',

	load: function() {
		return L.resolveDefault(callGetStatus(), { available: false });
	},

	render: function(st) {
		if (!st || !st.available)
			return E('em', [ '本机未检测到海思硬件加速接口' ]);

		var fc = st.flow_counts || {};
		var pfe = st.pfe || {};
		var ifc = pfe.ifc || {};
		var mcc = pfe.mcc || {};
		var all = (fc.hw_acc || 0) + (fc.no_acc || 0);
		var pct = all ? Math.round(fc.hw_acc * 1000 / all) / 10 : 0;

		var on = (st.enable == 1);
		var status = E('span', {
			'style': 'color:' + (on ? '#2e7d32' : '#9e9e9e') + ';font-weight:600'
		}, [ on ? '已开启' : '已关闭' ]);

		var rows = [
			[ '硬件加速', [ status, ' · 学习阈值 ', fmt(st.lrn_pkt_num), ' 包' ] ],
			[ '加速流表', fmt(fc.hw_acc) + ' 条硬件加速 / ' + fmt(all) + ' 条（' + pct + '%）' ],
			[ 'PFE NAPT 命中', fmt(ifc.ifc_napt) ],
			[ '上送 CPU', fmt(mcc.cap_tocpu) ]
		];

		return E('table', { 'class': 'table' }, rows.map(function(r) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td', 'style': 'width:40%' }, [ r[0] ]),
				E('td', { 'class': 'td' }, r[1] )
			]);
		}));
	}
});
