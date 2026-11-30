(function () {
  'use strict';
  var modal = document.getElementById('buildFromSrtModal');
  if (!modal || modal.dataset.wired) return;
  modal.dataset.wired = '1';
  var byId = function (id) { return document.getElementById(id); };
  var send = function (url, opts) {
    return (typeof authedFetch === 'function')
      ? authedFetch(url, opts)
      : fetch(url, Object.assign({ credentials: 'same-origin' }, opts || {}));
  };
  function setStatus(msg) { byId('buildFromSrtStatus').textContent = msg; }

  function open() {
    modal.style.display = 'flex';
    setStatus('');
    var sel = byId('buildFromSrtTrack');
    sel.innerHTML = '<option value="">Loading tracks...</option>';
    send('/api/admin/tracks', { headers: { Accept: 'application/json' } })
      .then(function (r) { return r.json(); })
      .then(function (body) {
        var list = Array.isArray(body) ? body : (body.tracks || body.data || []);
        if (!list.length) { sel.innerHTML = '<option value="">No tracks</option>'; return; }
        list.sort(function (a, b) { return String(a.title).localeCompare(String(b.title)); });
        sel.innerHTML = list.map(function (t) {
          var title = String(t.title).replace(/[<>&]/g, '');
          var dur = t.duration ? ' (' + Math.round(t.duration) + 's)' : '';
          return '<option value="' + t.id + '">' + title + dur + '</option>';
        }).join('');
      })
      .catch(function (e) {
        sel.innerHTML = '<option value="">Could not load tracks</option>';
        setStatus(String(e));
      });
  }

  function close() { modal.style.display = 'none'; }

  byId('buildFromSrtOpen').addEventListener('click', open);
  byId('buildFromSrtClose').addEventListener('click', close);
  byId('buildFromSrtCancel').addEventListener('click', close);

  byId('buildFromSrtSubmit').addEventListener('click', function () {
    var id = byId('buildFromSrtTrack').value;
    var files = byId('buildFromSrtFile').files || [];
    var file = files[0];
    if (!id) { setStatus('Choose a track first.'); return; }
    if (!file) { setStatus('Choose an .srt file first.'); return; }
    setStatus('Uploading...');
    var reader = new FileReader();
    reader.onload = function () {
      send('/api/admin/tracks/' + encodeURIComponent(id) + '/sync-from-srt', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify({
          srt: String(reader.result || ''),
          shift: Number(byId('buildFromSrtShift').value) || 0,
          music_gap: Number(byId('buildFromSrtMusicGap').value) || 3
        })
      })
        .then(function (r) {
          return r.json().then(function (b) { return { ok: r.ok, status: r.status, body: b }; });
        })
        .then(function (out) {
          if (!out.ok) {
            setStatus((out.body && (out.body.error || out.body.detail)) || ('Failed (HTTP ' + out.status + ')'));
            return;
          }
          setStatus(
            'Queued: ' + out.body.staged_cues + ' cues staged.\n' +
            'The job runs on GitHub Actions and writes only if every check passes.\n' +
            (out.body.run_url || '')
          );
        })
        .catch(function (e) { setStatus('Upload failed: ' + String(e)); });
    };
    reader.onerror = function () { setStatus('Could not read the file.'); };
    reader.readAsText(file, 'utf-8');
  });
})();
