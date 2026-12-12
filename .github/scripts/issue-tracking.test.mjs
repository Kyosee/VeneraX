import test from 'node:test';
import assert from 'node:assert/strict';
import { syncTracking } from './issue-tracking.mjs';

const repo = { owner: 'Kyosee', repo: 'VeneraX' };
const start = '<!-- venerax-tracking:start -->';
const end = '<!-- venerax-tracking:end -->';
const report = { number: 501, title: 'OCR 漏字', state: 'open', user: { login: 'reporter' }, body: '' };

function child(number, stateReason, extra = {}) {
  return { number, title: '嵌字', state: stateReason ? 'CLOSED' : 'OPEN', stateReason,
    labels: { nodes: [] }, repository: { nameWithOwner: 'Kyosee/VeneraX' }, ...extra };
}

function fixture(children = []) {
  const parent = { id: 'parent', body: `Intro\n${start}\nold\n${end}\n反馈说明`, state: 'OPEN',
    authorAssociation: 'OWNER', subIssues: { nodes: children, totalCount: children.length } };
  const context = { repo, eventName: 'issues', payload: { action: 'opened', issue: structuredClone(report) } };
  const f = { parent, context, all: [structuredClone(report)], links: [], edits: [], reads: 0, override: {} };
  const github = {
    rest: { issues: {
      get: async ({ issue_number }) => ({ data: f.all.find(i => i.number === issue_number) }),
      listForRepo: 'list',
      update: async params => { f.edits.push(params); parent.body = params.body; },
    } },
    paginate: async (method, params) => {
      assert.equal(method, 'list'); assert.equal(params.state, 'all'); return f.all;
    },
    graphql: async (query, args) => {
      if (query.includes('query Tracker')) {
        assert.deepEqual(args, { ...repo, number: 412 });
        f.onRead?.(++f.reads);
        return { repository: { issue: structuredClone(parent) } };
      }
      if (query.includes('query Candidate')) {
        const item = f.all.find(i => i.number === args.number);
        return { repository: { issue: { ...item, id: `child-${item.number}`, timelineItems: { totalCount: 0 }, ...f.override } } };
      }
      assert.match(query, /replaceParent:false/);
      assert.equal(args.parent, 'parent');
      const number = Number(args.child.slice(6));
      const item = f.all.find(i => i.number === number);
      f.links.push(number);
      parent.subIssues.nodes.push(child(number, item.state_reason, { title: item.title }));
      parent.subIssues.totalCount++;
    },
  };
  f.run = (options = {}) => syncTracking({ github, context, dryRun: false, ...options });
  return f;
}

test('links once, edits only the configured tracker and keeps the latest manual text', async () => {
  const f = fixture();
  f.onRead = n => { if (n === 2) f.parent.body += '\nNew paragraph'; };
  await f.run(); await f.run();
  assert.deepEqual(f.links, [501]); assert.equal(f.edits.length, 1);
  assert.deepEqual(Object.keys(f.edits[0]).sort(), ['body', 'issue_number', 'owner', 'repo']);
  assert.equal(f.edits[0].issue_number, 412);
  assert.ok(f.parent.body.startsWith(`Intro\n${start}`));
  assert.ok(f.parent.body.endsWith(`${end}\n反馈说明\nNew paragraph`));
  assert.match(f.parent.body, /- \[ \] \[#501\].*OCR and missed text/);
});

test('uses live child state when closed or reopened and separates duplicates and declined requests', async () => {
  const f = fixture([child(501), child(365, 'COMPLETED'), child(182, 'NOT_PLANNED'), child(191, 'COMPLETED'),
    child(511, 'DUPLICATE'), child(510, 'COMPLETED', { duplicateOf: { number: 365 } }),
    child(509, 'NOT_PLANNED', { labels: { nodes: [{ name: 'duplicate' }] } })]);
  f.context.payload.action = 'closed'; f.parent.subIssues.nodes[0] = child(501, 'COMPLETED');
  await f.run();
  const body = f.parent.body;
  assert.equal((body.match(/- \[x\]/g) ?? []).length, 7);
  assert.match(body, /Fixed or improved\n\n- \[x\] \[#501\].+\n- \[x\] \[#365\]/);
  assert.match(body, /Duplicate\n\n- \[x\] \[#511\].+\n- \[x\] \[#510\].+\n- \[x\] \[#509\].+\n- \[x\] \[#191\]/);
  assert.match(body, /Not planned\n\n- \[x\] \[#182\]/);
  f.parent.subIssues.nodes[0] = child(501); f.context.payload.action = 'reopened';
  await f.run(); assert.match(f.parent.body, /Open\n\n- \[ \] \[#501\]/);
  assert.deepEqual(f.links, []);
});

test('never links removed, reparented, locked or concurrently edited reports', async () => {
  for (const override of [{ timelineItems: { totalCount: 1 } }, { parent: { id: 'other' } }, { locked: true },
    { title: 'changed' }, { body: 'changed' }]) {
    const f = fixture(); f.override = override; await f.run(); assert.deepEqual(f.links, []);
  }
});

test('bulk scan previews without writes and repairs missing links using only local classification', async () => {
  const f = fixture(); f.context.eventName = 'workflow_dispatch'; f.context.payload = {};
  f.all.push({ ...report, number: 336 }, { ...report, number: 349 }, { ...report, number: 512, pull_request: {} },
    { ...report, number: 513, title: '翻译 API 超时' }, { ...report, number: 514, state: 'closed', state_reason: 'NOT_PLANNED' });
  const [preview] = await f.run({ dryRun: true });
  assert.deepEqual(preview.additions, [501, 514]); assert.deepEqual(f.edits, []); assert.deepEqual(f.links, []);
  f.context.eventName = 'schedule'; await f.run();
  assert.deepEqual(f.links, [501, 514]); assert.match(f.parent.body, /Not planned\n\n- \[x\] \[#514\]/);
});

test('skips closed, locked or untrusted parents and aborts on damaged markers or partial reads', async () => {
  for (const change of [{ state: 'CLOSED' }, { locked: true }, { authorAssociation: 'NONE' }]) {
    const f = fixture(); Object.assign(f.parent, change); await f.run();
    assert.deepEqual(f.links, []); assert.deepEqual(f.edits, []);
  }
  for (const body of ['', end + start, start + end + end, start + start + end]) {
    const f = fixture(); f.parent.body = body;
    await assert.rejects(f.run(), /managed tracking section/); assert.deepEqual(f.links, []); assert.deepEqual(f.edits, []);
  }
  const f = fixture(); f.parent.subIssues.totalCount = 5;
  await assert.rejects(f.run(), /Incomplete/); assert.deepEqual(f.edits, []);
});

test('uses hints and author supplements only on the matching event, without copying user Markdown', async () => {
  const f = fixture(); f.all[0].title = f.context.payload.issue.title = '译文印在脸上 @everyone #123';
  await f.run({ suggestion: 'translation-layout' }); assert.deepEqual(f.links, [501]);
  assert.doesNotMatch(f.parent.body, /@everyone|#123|印在脸上/);
  const g = fixture(); g.context.eventName = 'issue_comment';
  g.all[0].title = g.context.payload.issue.title = 'AI 翻译';
  g.context.payload.comment = { user: { login: 'other' }, body: '气泡里字体不一' };
  await g.run(); assert.deepEqual(g.links, []);
  g.context.payload.comment.user.login = 'reporter'; await g.run(); assert.deepEqual(g.links, [501]);
});
