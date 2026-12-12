import { trackers } from './issue-topics.mjs';
import { trackingTopic } from './issue-triage.mjs';

const START = '<!-- venerax-tracking:start -->';
const END = '<!-- venerax-tracking:end -->';
const headings = {
  open: '跟进中 / Open',
  completed: '已修复或改进 / Fixed or improved',
  duplicate: '重复反馈 / Duplicate',
  not_planned: '不计划处理 / Not planned',
  other: '其他关闭 / Other closures',
};

function status(issue, tracker) {
  if (issue.state === 'OPEN') return 'open';
  if (issue.duplicateOf || issue.stateReason === 'DUPLICATE' || tracker.duplicates?.includes(issue.number) ||
      issue.labels.nodes.some(label => label.name.toLowerCase() === 'duplicate')) return 'duplicate';
  if (issue.stateReason === 'NOT_PLANNED') return 'not_planned';
  return issue.stateReason === 'COMPLETED' ? 'completed' : 'other';
}

function markers(body) {
  const start = body.indexOf(START), end = body.indexOf(END);
  if (start < 0 || end <= start || start !== body.lastIndexOf(START) || end !== body.lastIndexOf(END)) {
    throw new Error('Expected a single managed tracking section');
  }
  return [start + START.length, end];
}

export function renderTracker(body, children, tracker, repository) {
  const [start, end] = markers(body);
  const groups = new Map();
  for (const issue of [...children].sort((a, b) => b.number - a.number)) {
    if (issue.repository.nameWithOwner !== repository) continue;
    const group = status(issue, tracker);
    if (!groups.has(group)) groups.set(group, []);
    // Never interpolate user-authored Markdown or private report details into a pinned issue.
    const summary = tracker.summaries?.[issue.number] ?? tracker.describe(issue.title);
    const ref = `[#${issue.number}](https://github.com/${repository}/issues/${issue.number})`;
    groups.get(group).push(`- [${group === 'open' ? ' ' : 'x'}] ${ref} · ${summary}`);
  }
  const sections = Object.entries(headings).filter(([key]) => groups.has(key))
    .map(([key, title]) => `### ${title}\n\n${groups.get(key).join('\n')}`);
  const lines = sections.join('\n\n') || '暂无子任务 / No sub-issues yet';
  return `${body.slice(0, start)}\n${lines}\n${body.slice(end)}`;
}

async function readTracker(github, repo, number) {
  const { repository } = await github.graphql(`query Tracker($owner:String!, $repo:String!, $number:Int!) {
    repository(owner:$owner, name:$repo) { issue(number:$number) {
      id body state locked authorAssociation
      subIssues(first:100) { totalCount nodes {
        number title state stateReason duplicateOf { number } repository { nameWithOwner } labels(first:100) { nodes { name } }
      } }
    } }
  }`, { ...repo, number });
  const issue = repository.issue;
  if (!issue || issue.locked || issue.state !== 'OPEN' ||
      !['OWNER', 'MEMBER', 'COLLABORATOR'].includes(issue.authorAssociation)) return;
  markers(issue.body);
  if (issue.subIssues.totalCount !== issue.subIssues.nodes.length) throw new Error('Incomplete sub-issue list');
  return issue;
}

async function eligibleChild(github, repo, candidate) {
  const { repository } = await github.graphql(`query Candidate($owner:String!, $repo:String!, $number:Int!) {
    repository(owner:$owner, name:$repo) { issue(number:$number) {
      id title body locked parent { id }
      timelineItems(last:1, itemTypes:[PARENT_ISSUE_REMOVED_EVENT]) { totalCount }
    } }
  }`, { ...repo, number: candidate.number });
  const issue = repository.issue;
  // Removing a child in GitHub is a persistent manual opt-out.
  if (issue && !issue.locked && !issue.parent && issue.timelineItems.totalCount === 0 &&
      issue.title === candidate.title && issue.body === (candidate.body ?? '')) return issue.id;
}

async function reports(github, context) {
  const { repo, eventName, payload } = context;
  if (eventName === 'schedule' || eventName === 'workflow_dispatch') {
    return github.paginate(github.rest.issues.listForRepo, { ...repo, state: 'all', per_page: 100 });
  }
  if (!payload.issue || payload.issue.pull_request || ['deleted', 'transferred', 'labeled', 'unlabeled'].includes(payload.action)) return [];
  return [(await github.rest.issues.get({ ...repo, issue_number: payload.issue.number })).data];
}

export async function syncTracking({ github, context, suggestion, dryRun = true }) {
  const { repo, payload } = context;
  const repository = `${repo.owner}/${repo.repo}`;
  if (repository !== 'Kyosee/VeneraX') return [];
  const candidates = await reports(github, context);
  const byTopic = new Map();
  for (const issue of candidates) {
    if (issue.pull_request || issue.number === 336 || issue.number === 349) continue;
    const current = issue.number === payload.issue?.number && issue.title === payload.issue.title && issue.body === payload.issue.body;
    const ownComment = current && payload.comment && payload.comment.user?.login === issue.user?.login && payload.action !== 'deleted';
    const topic = trackingTopic(issue, current ? suggestion : undefined, ownComment ? payload.comment.body : '');
    if (!topic) continue;
    if (!byTopic.has(topic)) byTopic.set(topic, []);
    byTopic.get(topic).push(issue);
  }

  const results = [];
  for (const tracker of trackers) {
    const parent = await readTracker(github, repo, tracker.number);
    if (!parent) continue;
    const existing = new Set(parent.subIssues.nodes.filter(c => c.repository.nameWithOwner === repository).map(c => c.number));
    const additions = [];
    for (const candidate of byTopic.get(tracker.topic) ?? []) {
      if (existing.has(candidate.number)) continue;
      const id = await eligibleChild(github, repo, candidate);
      if (!id) continue;
      if (!dryRun) {
        await github.graphql(`mutation Link($parent:ID!, $child:ID!) {
          addSubIssue(input:{issueId:$parent, subIssueId:$child, replaceParent:false}) { subIssue { number } }
        }`, { parent: parent.id, child: id });
      }
      additions.push(candidate.number);
    }
    // Re-read the native list and human text after linking, including changes made while queued.
    const latest = await readTracker(github, repo, tracker.number);
    if (!latest || latest.id !== parent.id) continue;
    const body = renderTracker(latest.body, latest.subIssues.nodes, tracker, repository);
    const changed = body !== latest.body;
    if (changed && !dryRun) {
      await github.rest.issues.update({ ...repo, issue_number: tracker.number, body });
    }
    results.push({ tracker: tracker.number, dryRun, additions, children: latest.subIssues.totalCount, changed });
  }
  return results;
}
