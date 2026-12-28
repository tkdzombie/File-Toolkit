const tabs = document.querySelector('.tabs');
const choices = [...tabs.querySelectorAll('button')];
const preview = document.querySelector('.window');
const shot = preview.querySelector('img');
const dark = preview.querySelector('source');
const caption = document.querySelector('figcaption span');
const dialog = document.querySelector('dialog');
const detail = dialog.querySelector('img');

function activate(button) {
  for (const choice of choices) {
    choice.setAttribute('aria-selected', choice === button);
    choice.tabIndex = choice === button ? 0 : -1;
  }
  const { image, dark: night, alt, caption: text } = button.dataset;
  preview.dataset.image = image;
  dark.srcset = 'media/' + (night || image) + '.png';
  shot.src = preview.href = 'media/' + image + '.png';
  shot.alt = alt;
  caption.textContent = text;
  const tools = document.querySelector('figcaption a');
  tools.href = 'https://github.com/tkdzombie/File-Toolkit/blob/main/' + (image === 'ocr' ? 'Windows/README.md' : 'Docs/Tools.md');
  tools.firstChild.nodeValue = image === 'ocr' ? '查看 Windows 工具 ' : '查看 Mac 工具 ';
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
activate(choices[0]);
tabs.hidden = false;

// Plain links still work without JavaScript or native dialog support.
if (typeof dialog.showModal === 'function') {
  preview.setAttribute('aria-haspopup', 'dialog');
  preview.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    dialog.dataset.image = preview.dataset.image;
    detail.src = shot.currentSrc || shot.src;
    detail.alt = shot.alt;
    dialog.showModal();
  });
  dialog.addEventListener('click', event => {
    if (event.target === dialog || event.target === detail) dialog.close();
  });
}
