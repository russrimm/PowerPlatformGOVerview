// Optional: opens a picture in a dialog. Without this file every picture is a link to the full-size image.
(function () {
  'use strict';
  var dlg = document.getElementById('lightbox');
  if (!dlg || typeof dlg.showModal !== 'function') { return; }
  var big = null;
  var cap = dlg.querySelector('.lb-cap');
  var close = dlg.querySelector('.lb-close');
  var body = dlg.querySelector('.lb-body');
  var opener = null;

  document.addEventListener('click', function (ev) {
    var link = ev.target.closest ? ev.target.closest('a[data-lightbox]') : null;
    if (!link || ev.button !== 0 || ev.ctrlKey || ev.metaKey || ev.shiftKey || ev.altKey) { return; }
    ev.preventDefault();
    var thumb = link.querySelector('img');
    var caption = link.parentNode.querySelector('figcaption');
    opener = link;
    big = document.createElement('img');
    big.src = link.getAttribute('href');
    big.alt = thumb ? thumb.alt : '';
    body.textContent = '';
    body.appendChild(big);
    cap.textContent = caption ? caption.textContent.replace(/\s+/g, ' ').trim() : '';
    dlg.showModal();
  });

  close.addEventListener('click', function () { dlg.close(); });
  dlg.addEventListener('click', function (ev) { if (ev.target === dlg) { dlg.close(); } });
  dlg.addEventListener('close', function () {
    body.textContent = '';
    if (opener) { opener.focus(); }
  });
}());
