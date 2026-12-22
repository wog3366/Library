// The copy buttons: <button data-copy="id of the text">.
(function () {
  var status = document.getElementById('copy-status');

  function selectText(element) {
    var range = document.createRange();
    range.selectNodeContents(element);
    var selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  }

  function flash(button, label) {
    var original = button.getAttribute('data-label') || button.textContent;
    button.setAttribute('data-label', original);
    button.textContent = label;
    status.textContent = label;
    setTimeout(function () { button.textContent = original; }, 1800);
  }

  document.querySelectorAll('[data-copy]').forEach(function (button) {
    button.addEventListener('click', function () {
      var element = document.getElementById(button.getAttribute('data-copy'));
      var text = element.textContent.trim();
      if (navigator.clipboard && window.isSecureContext) {
        navigator.clipboard.writeText(text).then(
          function () { flash(button, 'コピー済み'); },
          function () { selectText(element); flash(button, '選択しました'); }
        );
      } else {
        selectText(element);
        flash(button, '選択しました');
      }
    });
  });
})();
