const tabs = document.querySelector('.tabs');
const choices = [...tabs.querySelectorAll('button')];
const preview = document.querySelector('.window');
const shot = preview.querySelector('img');
const dark = preview.querySelector('source');
const caption = document.querySelector('figcaption span');
const dialog = document.querySelector('dialog');
const detail = dialog.querySelector('img');
const demo = document.querySelector('.wheel-demo');
const dial = demo.querySelector('.dial');
const tools = [...dial.querySelectorAll('button')];
const sample = demo.querySelector('.sample');
const sampleShot = sample.querySelector('img');
const hub = dial.querySelector('strong');
const hint = dial.querySelector('.hub span');
const wheelTab = choices.find(choice => choice.dataset.image === 'wheel');
const testLink = document.querySelector('.try-wheel');
let current = 6;
let drag = null;
let highlighted;
let dragging = false;

// A real desktop drop must not navigate the browser away from the example.
panelDropGuard();
function panelDropGuard() {
  const gallery = demo.closest('.gallery');
  gallery.addEventListener('dragover', event => {
    if (!event.dataTransfer?.types.includes('Files')) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = 'none';
    caption.textContent = '请把文件拖到桌面版 File Toolkit。网页只提供示例预览。';
  });
  gallery.addEventListener('drop', event => event.preventDefault());
  gallery.addEventListener('dragleave', event => {
    if (!gallery.contains(event.relatedTarget)) {
      caption.textContent = choices.find(item => item.getAttribute('aria-selected') === 'true').dataset.caption;
    }
  });
}

function highlight(index) {
  if (highlighted === index && dragging === (drag !== null)) return;
  highlighted = index;
  dragging = drag !== null;
  dial.style.setProperty('--mark', (index * 45 - 22.5) + 'deg');
  dial.style.setProperty('--selection', index < 0 ? 'transparent' : '#524bdc');
  tools.forEach((item, i) => item.classList.toggle('aim', index === i));
  hub.textContent = dragging && index >= 0 ? tools[index].dataset.tool : '示例 PDF';
  hint.textContent = !dragging ? '向外拖动' : index < 0 ? '松开取消' : '松开预览';
}

function showSample(index) {
  current = index;
  highlight(index);
  const title = tools[index].dataset.tool;
  tools.forEach((item, i) => {
    item.setAttribute('aria-pressed', i === index);
    item.tabIndex = i === index ? 0 : -1;
  });
  sample.querySelector('source').srcset = 'media/sample-' + index + '-dark.png';
  sampleShot.src = sample.href = 'media/sample-' + index + '.png';
  sampleShot.alt = '项目计划.pdf 的「' + title + '」菜单栏预览';
  demo.querySelector('.status').textContent = sampleShot.alt;
}

// Match the app's eight directions and the 59 / 164 centre radius.
function sector(event) {
  const box = dial.getBoundingClientRect();
  const x = (event.clientX - box.left) / box.width - 0.5;
  const y = (event.clientY - box.top) / box.height - 0.5;
  const r = Math.hypot(x, y);
  if (r > 0.5 || r < 59 / 328) return -1;
  return (Math.round(Math.atan2(x, -y) * 4 / Math.PI) + 8) % 8;
}

dial.addEventListener('pointerdown', event => {
  if (!event.isPrimary || event.button !== 0 || drag !== null) return;
  drag = event.pointerId;
  dial.setPointerCapture(drag);
  highlight(sector(event));
});
dial.addEventListener('pointermove', event => {
  if (event.pointerId === drag) highlight(sector(event));
});
function endDrag(event) {
  if (event.pointerId !== drag) return;
  const index = event.type === 'pointerup' ? sector(event) : -1;
  drag = null;
  if (index < 0) highlight(current);
  else showSample(index);
}
function cancelDrag() {
  if (drag === null) return;
  const pointer = drag;
  drag = null;
  if (dial.hasPointerCapture(pointer)) dial.releasePointerCapture(pointer);
  highlight(current);
}
window.addEventListener('blur', cancelDrag);
window.addEventListener('keydown', event => {
  if (event.key === 'Escape') cancelDrag();
});
for (const type of ['pointerup', 'pointercancel', 'lostpointercapture']) dial.addEventListener(type, endDrag);
tools.forEach((button, i) => {
  const radians = i * Math.PI / 4;
  button.style.left = (50 + 35 * Math.sin(radians)) + '%';
  button.style.top = (50 - 35 * Math.cos(radians)) + '%';
  button.addEventListener('click', event => {
    if (event.detail === 0) showSample(i);
  });
  button.addEventListener('keydown', event => {
    const clockwise = ['ArrowRight', 'ArrowDown'].includes(event.key);
    if (!clockwise && !['ArrowLeft', 'ArrowUp'].includes(event.key)) return;
    event.preventDefault();
    showSample((i + (clockwise ? 1 : 7)) % 8);
    tools[current].focus({preventScroll: true});
  });
});

function activate(button) {
  for (const choice of choices) {
    choice.setAttribute('aria-selected', choice === button);
    choice.tabIndex = choice === button ? 0 : -1;
  }
  const { image, dark: night, alt, caption: text } = button.dataset;
  const isWheel = button === wheelTab;
  preview.dataset.image = image;
  preview.hidden = isWheel;
  demo.hidden = !isWheel;
  if (isWheel) showSample(current);
  else {
    dark.srcset = 'media/' + (night || image) + '.png';
    shot.src = preview.href = 'media/' + image + '.png';
    shot.alt = alt;
  }
  caption.textContent = text;
  const docLink = document.querySelector('figcaption a');
  docLink.href = 'https://github.com/tkdzombie/File-Toolkit/blob/main/' + (isWheel ? 'Docs/Guide.md#访达快捷盘' : image === 'ocr' ? 'Windows/README.md' : 'Docs/Tools.md');
  docLink.firstChild.nodeValue = isWheel ? '快捷盘用法 ' : image === 'ocr' ? '查看 Windows 工具 ' : '查看 Mac 工具 ';
  preview.closest('figure').setAttribute('aria-labelledby', button.id);
}

const panel = preview.closest('figure');
panel.id = 'panel';
panel.setAttribute('role', 'tabpanel');
tabs.setAttribute('role', 'tablist');
tabs.setAttribute('aria-label', '选择功能预览');
choices.forEach((button, index) => {
  button.id = 'tab-' + button.dataset.image;
  button.setAttribute('role', 'tab');
  button.setAttribute('aria-controls', panel.id);
  button.addEventListener('click', () => activate(button));
  button.addEventListener('keydown', event => {
    const destinations = {
      ArrowRight: (index + 1) % choices.length,
      ArrowLeft: (index + choices.length - 1) % choices.length,
      Home: 0,
      End: choices.length - 1
    };
    if (!Object.hasOwn(destinations, event.key)) return;
    event.preventDefault();
    const next = choices[destinations[event.key]];
    next.focus();
    activate(next);
  });
});
activate(location.hash === '#wheel' ? wheelTab : choices[0]);
testLink.hidden = false;
testLink.addEventListener('click', () => activate(wheelTab));
window.addEventListener('hashchange', () => {
  if (location.hash === '#wheel') activate(wheelTab);
});
tabs.hidden = false;

// Plain links still work without JavaScript or native dialog support.
if (typeof dialog.showModal === 'function') {
  for (const link of [preview, sample]) {
    link.setAttribute('aria-haspopup', 'dialog');
    link.addEventListener('click', event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      const image = link.querySelector('img');
      dialog.dataset.image = preview.dataset.image;
      detail.src = image.currentSrc || image.src;
      detail.alt = image.alt;
      dialog.showModal();
    });
  }
  dialog.addEventListener('click', event => {
    if (event.target === dialog || event.target === detail) dialog.close();
  });
}
