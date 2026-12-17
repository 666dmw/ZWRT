'use strict';
'require view';
'require fs';
'require ui';

// Ookla 测速耗时较长，放宽 RPC 超时
if (typeof L !== 'undefined') { L.env.rpctimeout = 180; }

var NL = String.fromCharCode(10);
var TAB = String.fromCharCode(9);

return view.extend({
	load: function() {
		return fs.exec('/usr/bin/waninfo').then(function(r) {
			return (r && r.stdout) ? r.stdout : '';
		}).catch(function() {
			return '';
		});
	},

	render: function(raw) {
		var rows = (raw || '').split(NL)
			.filter(function(l) { return l.length > 0; })
			.map(function(l) { return l.split(TAB); });

		var badge = function(up) {
			var ok = (up === '在线');
			return E('span', {
				style: 'padding:2px 8px;border-radius:10px;font-size:12px;color:#fff;background:' +
					(ok ? '#0a7d32' : '#c0392b')
			}, up);
		};

		var row = function(f) {
			// f: iface name role up ip gw isp pub
			return E('tr', { class: 'tr' }, [
				E('td', { class: 'td' }, [
					E('strong', {}, f[1]),
					E('div', { style: 'color:#888;font-size:12px' }, f[2])
				]),
				E('td', { class: 'td' }, badge(f[3])),
				E('td', { class: 'td' }, f[4]),
				E('td', { class: 'td' }, f[5]),
				E('td', { class: 'td' }, f[6]),
				E('td', { class: 'td' }, f[7])
			]);
		};

		var refresh = function() {
			ui.showModal('刷新中', [ E('p', { class: 'spinning' }, '正在重新探测线路…') ]);
			return fs.exec('/usr/bin/waninfo', [ 'refresh' ]).then(function() {
				window.location.reload();
			}).catch(function() {
				ui.hideModal();
			});
		};

		var toggle = function() {
			if (!confirm('确定切换主备线路？\n\n切换后 mwan3 会重启策略，正在连接会短暂中断。'))
				return;
			ui.showModal('切换中', [ E('p', { class: 'spinning' }, '正在交换主备优先级…') ]);
			return fs.exec('/usr/bin/waninfo', [ 'toggle' ]).then(function(r) {
				if (r.code) { ui.hideModal(); ui.addNotification(null,E('p',{},r.stdout || '切换失败')); return; }
				window.location.reload();
			}).catch(function(e) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, '切换失败：' + e));
			});
		};

		var speedtest = function(iface, label, mode) {
			mode = mode || 'both';

			var title = (mode === 'up') ? '测上行' : (mode === 'down' ? '测下行' : '测上下行');
			var how = (mode === 'up') ? 'Ookla' :
				(mode === 'down' ? 'Cloudflare' : 'Cloudflare + Ookla');
			var wait = (mode === 'down') ? '约 12 秒' : (mode === 'up' ? '约 25 秒' : '约 35 秒');
			var maxTries = (mode === 'down') ? 15 : (mode === 'up' ? 30 : 40);

			var done = function(ok, msg) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, msg), ok ? 'info' : 'danger');
			};

			ui.showModal('测速中', [ E('p', { class: 'spinning' },
				'正在通过 ' + label + ' ' + title + '（' + how + '），' + wait + '…') ]);

			return fs.exec('/usr/bin/netspeed', [ 'bg', iface, '8', '4', mode ], 15000).then(function() {
				var tries = 0;

				var check = function() {
					tries++;

					return fs.read('/tmp/netspeed.result').then(function(txt) {
						txt = (txt || '').trim();

						// 接口不可用，立即报错，不重试
						if (txt.indexOf('接口无') >= 0) {
							done(false, label + '：线路未连接（无 IPv4 地址），无法测速');
							return;
						}

						var f = txt.split(String.fromCharCode(9));
						var hasNum = f.length >= 5 &&
							!isNaN(parseFloat(f[1])) && !isNaN(parseFloat(f[3])) &&
							(parseFloat(f[1]) + parseFloat(f[3]) > 0);

						if (hasNum) {
							var msg;
							if (mode === 'up')
								msg = label + ' 上行 ' + f[3] + ' Mbps（' + f[4] + ' MB/s）';
							else if (mode === 'down')
								msg = label + ' 下行 ' + f[1] + ' Mbps（' + f[2] + ' MB/s）';
							else
								msg = label + '：下行 ' + f[1] + ' Mbps（' + f[2] + ' MB/s），上行 ' + f[3] + ' Mbps（' + f[4] + ' MB/s）';
							done(true, msg);
							return;
						}

						if (tries > maxTries) {
							done(false, '测速超时（' + label + '）' + (txt ? '，最后输出：' + txt.substr(0, 80) : ''));
							return;
						}

						return new Promise(function(r) { setTimeout(r, 2000); }).then(check);
					}).catch(function() {
						if (tries > maxTries) { done(false, '测速超时（' + label + '）'); return; }
						return new Promise(function(r) { setTimeout(r, 2000); }).then(check);
					});
				};

				return new Promise(function(r) { setTimeout(r, 3000); }).then(check);
			}).catch(function(err) {
				done(false, '测速启动失败：' + err);
			});
		}

		var body = rows.length
			? rows.map(row)
			: [ E('tr', {}, [ E('td', { colspan: 6, style: 'color:#c00;padding:12px' }, '未取到线路信息') ]) ];

		return E('div', { class: 'cbi-map' }, [
			E('h2', { name: 'content' }, '线路信息'),
			E('div', { class: 'cbi-section' }, [
				E('div', { class: 'cbi-section-node' }, [
					E('table', { class: 'table' }, [
						E('tr', { class: 'tr table-titles' }, [
							E('th', { class: 'th' }, '线路'),
							E('th', { class: 'th' }, '状态'),
							E('th', { class: 'th' }, '接口 IP'),
							E('th', { class: 'th' }, '光猫 LAN'),
							E('th', { class: 'th' }, '运营商'),
							E('th', { class: 'th' }, '公网 IP')
						])
					].concat(body))
				]),
				E('div', { class: 'cbi-section-node' }, [
					E('p', { style: 'color:#888;font-size:12px' },
						'默认 WAN1 优先，WAN2 备用。先配置 wan2 并给两条接口设置不同跃点数，再应用主备方案。' +
						'光猫 LAN 即该线路的下一跳网关。运营商与公网 IP 有 10 分钟缓存。')
				])
			]),
			E('div', { class: 'cbi-page-actions' }, [
				E('button', {class:'btn cbi-button cbi-button-apply',click:ui.createHandlerFn(this,function(){
					if(!confirm('将替换当前 mwan3 配置并重启服务。首次应用前会备份至 /etc/mwan3.pre-sr1010。继续吗？')) return;
					return fs.exec('/usr/bin/waninfo',['apply']).then(function(r){
						if(r.code) return ui.addNotification(null,E('p',{},r.stdout || '应用失败'));
						window.location.reload();
					});
				})},'应用主备方案'), ' ',
				E('button', {
					class: 'btn cbi-button cbi-button-negative',
					click: ui.createHandlerFn(this, toggle),
					style: 'font-weight:bold'
				}, '一键切换主备'),
				' ',
				E('button', {
					class: 'btn cbi-button cbi-button-action',
					click: ui.createHandlerFn(this, function() { return speedtest('wan', 'WAN1', 'down'); })
				}, '测下行 WAN1'),
				' ',
				E('button', {
					class: 'btn cbi-button cbi-button-action',
					click: ui.createHandlerFn(this, function() { return speedtest('wan2', 'WAN2', 'down'); })
				}, '测下行 WAN2'),
				' ',
				E('button', {
					class: 'btn cbi-button cbi-button-add',
					click: ui.createHandlerFn(this, function() { return speedtest('wan', 'WAN1', 'up'); })
				}, '测上行 WAN1'),
				' ',
				E('button', {
					class: 'btn cbi-button cbi-button-add',
					click: ui.createHandlerFn(this, function() { return speedtest('wan2', 'WAN2', 'up'); })
				}, '测上行 WAN2'),
				' ',
				E('button', {
					class: 'btn cbi-button',
					click: ui.createHandlerFn(this, refresh)
				}, '重新探测')
			])
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
