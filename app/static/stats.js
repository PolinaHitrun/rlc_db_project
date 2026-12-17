let tagChart = null;
let annotatorChart = null;
let cefrChart = null;

function renderChart(existing, canvasId, type, labels, values, label) {
  if (existing) existing.destroy();
  const ctx = document.getElementById(canvasId).getContext('2d');
  return new Chart(ctx, {
    type,
    data: {
      labels,
      datasets: [{
        label,
        data: values,
        backgroundColor: 'rgba(16, 58, 37, 0.78)',
        borderColor: '#103a25',
        borderWidth: 1,
      }],
    },
    options: {
      responsive: true,
      plugins: { legend: { display: false } },
      scales: type === 'bar' ? { y: { beginAtZero: true } } : {},
    },
  });
}

async function loadAudit() {
  const rows = await (await fetch('/audit?limit=12')).json();
  document.getElementById('auditBody').innerHTML = rows.map(r => `
    <tr>
      <td>#${r.ann_id}</td>
      <td>${r.old_status || '—'}</td>
      <td><b>${r.new_status}</b></td>
      <td>${r.changed_at}</td>
    </tr>
  `).join('');
}

async function loadStats() {
  const data = await (await fetch('/stats')).json();
  document.getElementById('kpiDocs').textContent = data.summary.documents ?? 0;
  document.getElementById('kpiSents').textContent = data.summary.sentences ?? 0;
  document.getElementById('kpiAnns').textContent = data.summary.annotations ?? 0;

  const topTags = (data.by_tag || []).slice(0, 12);
  tagChart = renderChart(
    tagChart,
    'tagChart',
    'bar',
    topTags.map(t => t.tag_code),
    topTags.map(t => t.total),
    'Аннотаций'
  );

  const byAnn = data.by_annotator || [];
  annotatorChart = renderChart(
    annotatorChart,
    'annotatorChart',
    'bar',
    byAnn.map(a => `${a.name} (${a.role})`),
    byAnn.map(a => a.total),
    'Аннотаций'
  );

  const byCefr = data.by_cefr || [];
  cefrChart = renderChart(
    cefrChart,
    'cefrChart',
    'bar',
    byCefr.map(c => c.level),
    byCefr.map(c => c.total),
    'Документов / записей'
  );

  await loadAudit();
}

async function runProcedure() {
  const minConf = document.getElementById('minConf').value;
  const res = await (await fetch(`/procedures/auto-approve?min_confidence=${minConf}`, {
    method: 'POST',
  })).json();
  document.getElementById('procMsg').textContent = `Подтверждено аннотаций: ${res.affected}`;
  await loadStats();
}

loadStats();