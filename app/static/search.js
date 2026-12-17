let activeSentenceId = null;
let selectedTags = [];

function extractSingleTags(rawTags) {
  const set = new Set();
  rawTags.forEach(t => {
    const code = (t.tag_code || '').trim();
    if (!code) return;
    code.split(/[,+]/).forEach(part => {
      const clean = part.trim();
      if (clean) set.add(clean);
    });
  });
  return Array.from(set).sort((a, b) => a.localeCompare(b));
}

function renderChips() {
  const box = document.getElementById('comboChips');
  if (!selectedTags.length) {
    box.innerHTML = '';
    return;
  }
  box.innerHTML = selectedTags.map(tag => `
    <span class="chip">
      ${tag}
      <button type="button" onclick="removeTag('${tag.replace(/'/g, "\\'")}')">×</button>
    </span>
  `).join('') + `<button type="button" class="sm ghost" onclick="clearTags()">Очистить</button>`;
}

function addTagToCombo(tag) {
  const clean = (tag || '').trim();
  if (!clean) return;
  if (!selectedTags.includes(clean)) {
    selectedTags.push(clean);
    renderChips();
    loadSentences();
  }
}

function onBaseTagPick() {
  const sel = document.getElementById('baseTagSelect');
  if (!sel.value) return;
  addTagToCombo(sel.value);
  sel.value = '';
}

function removeTag(tag) {
  selectedTags = selectedTags.filter(t => t !== tag);
  renderChips();
  loadSentences();
}

function clearTags() {
  selectedTags = [];
  renderChips();
  loadSentences();
}

async function init() {
  const meta = await (await fetch('/meta')).json();
  const langSel = document.getElementById('langSelect');
  meta.languages.forEach(l => {
    langSel.innerHTML += `<option value="${l}">${l}</option>`;
  });

  const singleTags = extractSingleTags(meta.tags);
  const baseTagSel = document.getElementById('baseTagSelect');
  const newTag = document.getElementById('newTag');
  singleTags.forEach(tag => {
    baseTagSel.innerHTML += `<option value="${tag}">${tag}</option>`;
    newTag.innerHTML += `<option value="${tag}">${tag}</option>`;
  });
  newTag.value = '';

  const newAnn = document.getElementById('newAnnotator');
  meta.annotators.forEach(a => {
    const opt = `<option value="${a.annotator_id}">${a.name} (${a.role})</option>`;
    newAnn.innerHTML += opt;
  });
  newAnn.value = '';

  renderChips();
  await loadSentences();
}

async function loadSentences() {
  const params = new URLSearchParams();
  const lang = document.getElementById('langSelect').value;
  const mode = document.getElementById('matchMode').value;
  const q = document.getElementById('searchInput').value.trim();
  if (lang) params.append('native_lang', lang);
  if (selectedTags.length) {
    params.append('tags', selectedTags.join(','));
    params.append('match_mode', mode);
  }
  if (q) params.append('search', q);

  const rows = await (await fetch(`/sentences?${params}`)).json();
  const box = document.getElementById('sentList');
  box.innerHTML = '';
  rows.forEach(r => {
    const el = document.createElement('div');
    el.className = 'sent-row' + (r.sentence_id === activeSentenceId ? ' active' : '');
    el.onclick = () => openSentence(r.sentence_id);
    el.innerHTML = `
      <div class="sent-meta">
        <span>#${r.sentence_id} · ${r.native_lang} · ${r.cefr_level || '—'}</span>
        <span>аннотаций: ${r.ann_count}</span>
      </div>
      <div class="sent-body">${r.raw_text}</div>
    `;
    box.appendChild(el);
  });
  if (rows.length && !activeSentenceId) {
    openSentence(rows[0].sentence_id);
  }
}

async function openSentence(id) {
  activeSentenceId = id;
  const data = await (await fetch(`/sentences/${id}/annotations`)).json();
  const s = data.sentence;
  let highlighted = s.raw_text;
  data.annotations.forEach(a => {
    if (a.quote && highlighted.includes(a.quote)) {
      highlighted = highlighted.replace(a.quote, `<span class="mark">${a.quote}</span>`);
    }
  });

  document.getElementById('detailHeader').textContent =
    `Документ: ${s.title} · Язык: ${s.native_lang} · CEFR: ${s.cefr_level || '—'}`;
  document.getElementById('detailText').innerHTML =
    `<div>${highlighted}</div><div class="sent-meta" style="margin-top:6px;">Эталон: ${s.corrected_text || '—'}</div>`;
  document.getElementById('createBox').style.display = 'block';

  const tbody = document.getElementById('annBody');
  tbody.innerHTML = data.annotations.map(a => `
    <tr>
      <td>${a.ann_id}</td>
      <td><b>${a.tag_code}</b></td>
      <td>${a.quote}</td>
      <td>${a.correction || '—'}</td>
      <td>${a.annotator}</td>
      <td>${a.confidence}</td>
      <td><span class="status-pill ${a.status}">${a.status}</span></td>
      <td>
        <button class="sm" onclick="changeStatus(${a.ann_id}, 'approved')">OK</button>
        <button class="sm ghost" onclick="changeStatus(${a.ann_id}, 'rejected')">No</button>
        <button class="sm ghost" onclick="removeAnnotation(${a.ann_id})">Del</button>
      </td>
    </tr>
  `).join('');
}

async function changeStatus(annId, status) {
  await fetch(`/annotations/${annId}/status`, {
    method: 'PATCH',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ status }),
  });
  await openSentence(activeSentenceId);
}

async function removeAnnotation(annId) {
  await fetch(`/annotations/${annId}`, { method: 'DELETE' });
  await openSentence(activeSentenceId);
  await loadSentences();
}

async function createAnnotation() {
  const msg = document.getElementById('formMsg');
  msg.textContent = '';
  const annotatorId = Number(document.getElementById('newAnnotator').value);
  const tagCode = document.getElementById('newTag').value;
  const errorSpan = document.getElementById('newSpan').value.trim();
  const correction = document.getElementById('newCorr').value.trim();

  if (!tagCode || !annotatorId || !errorSpan) {
    msg.textContent = 'Выберите тег, разметчика и укажите фрагмент с ошибкой';
    return;
  }

  const payload = {
    sentence_id: activeSentenceId,
    annotator_id: annotatorId,
    tag_code: tagCode,
    quote: errorSpan,
    correction,
    confidence: 1.0,
  };
  const res = await fetch('/annotations', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
  if (!res.ok) {
    const err = await res.json();
    msg.textContent = err.detail || 'Ошибка сохранения';
    return;
  }
  document.getElementById('newTag').value = '';
  document.getElementById('newAnnotator').value = '';
  document.getElementById('newSpan').value = '';
  document.getElementById('newCorr').value = '';
  await openSentence(activeSentenceId);
  await loadSentences();
}

init();