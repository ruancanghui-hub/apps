'use strict';
const modal = document.querySelector('dialog');
const extra = document.querySelector('#new');
const page = document.querySelector('#page');
const apple = document.querySelector('#harvest');
let channel = 'ios-main';
let apples = 0;
apple.onclick = () => {
  document.querySelector('#score').textContent = String(++apples);
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
    apple.animate([{ transform: 'scale(.9)' }, { transform: 'scale(1.13)' }, { transform: 'scale(1)' }], 320);
  }
};
for (const button of document.querySelectorAll('[data-channel]')) {
  button.onclick = () => {
    channel = button.dataset.channel;
    for (const b of document.querySelectorAll('[data-channel]')) b.setAttribute('aria-pressed', b === button);
  };
}
extra.onclick = () => {
  const adding = extra.getAttribute('aria-pressed') !== 'true';
  extra.setAttribute('aria-pressed', adding);
  extra.textContent = adding ? '− 移除星狐弹弹' : '＋ 加入星狐弹弹';
};

function launch(source, position) {
  const frame = document.createElement('iframe');
  frame.title = '更多作品';
  const hash = new URLSearchParams({ s: source, c: channel, p: position });
  const adding = extra.getAttribute('aria-pressed') === 'true';
  if (window.__OFFLINE_HOST_HTML__) {
    frame.setAttribute('sandbox', 'allow-scripts');
    frame.srcdoc = window.__OFFLINE_HOST_HTML__
        .replace('__DEMO_SOURCE__', source)
        .replace('__DEMO_CHANNEL__', channel)
        .replace('__DEMO_ADD__', String(adding));
  } else {
    frame.src = '../v1/#' + hash;
    frame.onload = () => {
      if (!adding) return;
      const demo = frame.contentWindow;
      const data = demo.__APP_SHELF_PREVIEW__;
      data.catalog.views[source + '/' + channel].find(group => group.category === 'game').items.push('spark');
      demo.appShelfRefresh(data);
    };
  }
  document.querySelector('#origin').textContent = (source === 'orchard' ? '果园蛇蛇' : 'LessDo')
      + (channel === 'ios-main' ? ' · iOS' : ' · Android');
  page.replaceChildren(frame);
  modal.showModal();
}
for (const button of document.querySelectorAll('[data-source]')) {
  button.onclick = () => launch(button.dataset.source, button.dataset.position);
}
document.querySelector('#back').onclick = () => modal.close();
modal.onclose = () => page.replaceChildren();
