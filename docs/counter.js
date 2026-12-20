const frameworks = document.querySelectorAll('.switch button');
const source = document.querySelector('#source');
for (const button of frameworks) {
  button.addEventListener('click', () => {
    for (const option of frameworks) {
      const selected = option === button;
      const id = option.getAttribute('aria-controls');
      option.setAttribute('aria-pressed', String(selected));
      document.getElementById(id).hidden = !selected;
      if (selected) source.hash = id;
    }
  });
}
document.querySelector('.switch').hidden = false;

const count = document.querySelector('#count');
const result = document.querySelector('#result');
const increment = document.querySelector('#increment');
const reset = document.querySelector('#reset');
const promptText = result.textContent;

increment.disabled = false;
reset.hidden = false;
increment.addEventListener('click', () => {
  count.value = String(Number(count.value) + 1);
  const matches = count.value === '2';
  result.dataset.match = String(matches);
  result.textContent = matches
    ? '✓ The count matches the expected value of 2.'
    : `Expected 2, got ${count.value}. Reset to try again.`;
});
reset.addEventListener('click', () => {
  count.value = '1';
  delete result.dataset.match;
  result.textContent = promptText;
});
