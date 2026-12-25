// Pieces shared by the three layouts of round 3. A page calls board([[caption, class, html], ...]).
const ic = (n, c = '') => `<i data-icon="${n}" class="${c}"></i>`
const round = (n) => `<div class="round chip">${ic(n)}</div>`
const view = (p) => `<div class="view photo" data-photo="${p}"></div><div class="rec"><i></i><i></i><i></i><i></i></div>`
const place = (n) => `<div class="pill chip">${n ? `${ic('pin', 'pin')}<span class="m">${n}</span>` : '<span class="wait">場所を調べています…</span>'}${ic('down')}</div>`
const top3 = (mid, taken) => `<div class="top">${round('close')}${mid}${round(taken ? 'more' : 'flashOff')}</div>`
const shutter = '<div class="press shutter"></div>'
const first = '<b class="m">はじめての1枚を撮りましょう</b><span>位置情報を許可すると、お店ごとに写真をまとめられます。</span>'
const places = `<div class="find">${ic('search')}店名で検索</div><p class="say">選んだ場所が、いまの食事の3品すべての場所になります。</p>
  <div class="row">${ic('home')}<span class="m">家</span></div><div class="row">${ic('pin')}<span class="m">道玄坂</span></div>
  <p class="head">以前記録した店</p><div class="row">${ic('shop')}<span class="m">喫茶 ゆげ</span>${ic('check', 'ok')}</div><div class="row">${ic('shop')}<span class="m">洋食 こまち</span></div>`
const board = (cells) => document.write(`<div class="board">${cells.map(([cap, cls, html]) =>
  `<div class="cell"><div class="cap">${cap}</div><div class="phone ${cls}">${html}</div></div>`).join('')}</div>`)
