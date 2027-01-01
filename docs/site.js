const preview = document.querySelector('#preview');
const tabs = document.querySelectorAll('.switch button');
const modal = document.querySelector('dialog');
function show(editor) {
  preview.src = editor ? 'images/editor.png' : 'images/recorder.png';
  preview.alt = editor ? 'FrameTap editor with zoom timeline and trim controls' : 'FrameTap recorder with display, window and area capture options';
  tabs.forEach((tab,i) => tab.setAttribute('aria-pressed', String(Boolean(i) === editor)));
}
tabs.forEach((tab,i) => tab.onclick = () => show(Boolean(i)));
function enlarge() {
  const image = modal.querySelector('img');
  image.src = preview.src;
  image.alt = preview.alt;
  modal.showModal();
}
document.querySelector('.shot').onclick = enlarge;
document.querySelector('#showEditor').onclick = () => { show(true); enlarge(); };
modal.onclick = () => modal.close();
function install() {
  if (location.hash === '#install') document.getElementById('install').open = true;
}
document.querySelector('.install').onclick = () => document.getElementById('install').open = true;
window.addEventListener('hashchange',install);
install();
