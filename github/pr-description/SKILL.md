---
name: pr-description
description: Write or revise a PR description that orients a reviewer to the context, the reasons, and the judgment calls behind a change, without restating what the diff, the commits, and CI already show. Use when asked to draft, write, or revise a pull request description.
metadata:
  author: Garrick Aden-Buie (@gadenbuie)
  version: "1.0"
---

# PR description

Write the description for a reviewer who cares about the change and its impact on the project, but hasn't followed the work closely. The diff already shows what changed; the description's job is orientation: the situation the work came from, why the work was needed and this approach was chosen, and the judgment calls where a reasonable implementer might have done something differently.

Treat the description as a retrospective proposal. A design proposal records the question, the options explored, what was agreed, what was set aside, what work is selected and what is not, and what stays open, for work that will be done. A PR description covers the same ground for work that was done. The proposal's summary becomes the Opening, its motivation becomes Motivation, what was agreed and set aside become Decisions, the selected work becomes Scope, and open questions stay open questions. One thing has no counterpart in a proposal: the decisions the work itself forced. They are often what a reviewer most needs.

The diff, the commit history, and the CI run already describe the mechanics, so do not include:

- A file inventory or a commit-by-commit walkthrough.
- A restatement of the diff.
- A list of test commands with pass counts, or a narration of CI runs.
- A reference to anything a reviewer can't open: internal work tracking, local issues, review or planning tools, or records the harness keeps. Name such a reference only when the user asks for it.

The description answers five questions: what the PR does, why it was needed, which decisions shaped it and why, what was set aside or left out, and where the reviewer should apply their own judgment.

## Gather the material

Scope: what the user names; otherwise the latest work in this conversation, committed or not; otherwise uncommitted changes; otherwise the current branch against its base. The base is not necessarily `main`: for a stacked branch it is the branch's parent in the stack. If the base is unclear, ask.

If the repository has a pull request template, use its headings and fill them with the content this skill describes. Keep the template's checklists, and remove a template section only when the template marks it optional.

Read the diff stat, the commit messages, and enough of the diff to describe the change in behavior and to spot the choices it makes. Decisions are usually written down: in plans, tracker items, issue threads, review threads, commit messages, this conversation, or records the harness keeps, such as a session-recall tool. Read what is easily available there, and only what answers the five questions. From those sources, infer where the decisions came from, and read the change for their traces: a reversal of direction in the commit history, a plan or issue the code doesn't follow, a review that changed course, a choice between reasonable paths. When a decision's reason isn't recorded anywhere you looked, ask the user rather than inventing one; if nothing records why the work was done at all, ask for the motivation in one question before drafting. Never leave a placeholder in the draft. Check consequential claims against the code.

When the change serves or strains a goal the project has stated, in a README, design documents, or decision records, find that statement and use its terms. Cite a goal only when it explains a decision. A sentence that only says the change fits the vision adds nothing.

The description stands alone. Link to issues and plans, and restate in a sentence or two what the reviewer needs from them. When an issue already covers the background, keep this part short and focus on what changed since the issue was written.

## Ground the description

Build the account from the people down to the change, never from the code up. Before drafting, be able to say:

- What the user, or the developer as a user of the code, sees, tries to do, and expects.
- What the project is for, and which goal or earlier decision this change serves.
- What the change was meant to guarantee, and why that was reasonable. For a fix, how the old behavior failed the expectation, and the condition that triggered it.

These feed the Opening and Motivation. They are not sections of their own.

## Size the description

First size the description to the change. The budget counts the body and is a limit, not a target:

| Change | Budget | Sections |
| --- | --- | --- |
| Small: roughly under 150 changed lines, or a mechanical refactor such as a rename or a move | about 150 words | Opening. Give the reason in the opening. If there is a call a reviewer should check, add it as one sentence or a short Decisions section. |
| Medium | about 300 words | Opening, Testing, and each section below whose trigger applies |
| Large or complicated: many modules, new behavior across packages, or a design a reviewer must evaluate | about 600 words | Every section below whose trigger applies, with room for more decisions and alternatives |

## The sections

Use the sections in this order. Each section after the opening gets a `##` heading with its name in the description. Omit a section entirely when there is nothing to say in it; never keep a section to report "none". State each fact once. The common repeats are Scope restating the Opening, Decisions restating the Motivation, and a reason given again under Open questions.

### Opening

Always present, with no heading, in one or two short paragraphs.

- Begin with one or two full sentences, each with a subject, that say what the PR does. For example: "This PR fixes a crash when a file is deleted while it is still being saved." or "Saved searches now survive a restart, instead of being lost when the app closes." A reader should be able to tell from the wording whether it is a fix, a refactor, or a new feature, and whether behavior changes. Don't use a label such as "Fix:", and don't start with a verb that has no subject. Keep code names out when the change can be described as behavior.
- If the summary doesn't make the problem clear, describe it concretely in a sentence or two: what a user or developer saw, or couldn't do.
- When the PR serves a larger goal, such as a stack or a PR into a feature branch, name that goal.
- If the change breaks existing behavior or requires action from users or downstream code, say so here, and give the migration under Scope.
- If a question must be answered before the PR can merge, ask it here directly.
- Start the opening with the issue references, one line per issue: `Fixes #N` or `Closes #N` when the PR resolves the issue, and `For #N` or `Related to #N` when it only relates to it, so that merging the PR doesn't close it.

### Motivation

When the opening can't carry the reason: what users or developers experienced, and which project goal or earlier decision this serves. Take only what this PR's reviewer needs.

### Decisions

Whenever the change involved a choice a reviewer can't see from the diff; on medium and large changes there almost always is one. Give each decision its specific reason, and say who made it when that matters. Write the decisions as a paragraph or as bullets with a bold lead, without subheadings.

- **Decided before the work.** The approach the plan, issue, or maintainers settled, with a link to where it was settled. The reviewer should know what not to argue again without new information.
- **Decided during the work.** Choices the work itself forced, especially where a reasonable implementer might have chosen differently. Name the choice, the alternative, and the reason. These are what the reviewer should think through themselves.
- **Set aside.** For either group, the alternative a reviewer would most likely raise and why it wasn't taken. A large change can list a few more, each with a bold name and one sentence.

When a reason applies beyond this PR, state it as the general rule it is, so the reviewer can judge the rule and later work can follow it. Leave out a group that has nothing in it. Prefer the specific reason over the general one: "the cache is keyed by user rather than by session, because sessions are recreated at every login and a session key would have emptied the cache on each visit", not "improves performance".

### Scope

When the PR makes several distinct changes the opening can't name, or deliberately leaves related work out: a short list of behavior and responsibility changes, each with a short bold lead and a sentence or two.

- Name new settings and changed defaults.
- Keep unrelated fixes visibly separate rather than inventing a common thread.
- Say what is not included when a reviewer would otherwise expect it.
- When part of the change touches security, persisted data, or a public interface, say which part, so the reviewer knows where to look hardest.
- Name documentation updated with the work, or documentation that will need updating.
- Where it helps the reviewer find the code, give the role and the path, for example "the panel owner (`src/panel/owner.ts`)". This is not a file inventory.

### Open questions

When any remain: what is undecided, and what each direction would mean. A question the reviewer must answer before merging goes in the opening as a direct question. A deferred question links to its follow-up issue when one exists.

### Testing

Only when it tells the reviewer something the diff and CI can't. Leave the section out otherwise.

- When the PR adds or changes tests, say what the tests verify about the behavior, in a sentence or two, and what they deliberately leave uncovered.
- When the change needs verification CI can't run, name the checks you performed and the ones the reviewer should still do. Attribute evidence accurately.
- Steps that must happen after merge are not testing; give them their own final line.

### Release notes

Only when the repository keeps a changelog (such as `CHANGELOG.md` or `NEWS.md`), the change is visible to users on a public surface, and the PR doesn't already add its own entry: an entry the release process can copy into the changelog, written in the style of recent entries. Internal refactors, tests, and docs-only changes get none.

## Write it well

Orient the reader before describing the change. A reviewer who hasn't followed the work can't judge a change to a mechanism they haven't been shown. Before the first sentence about what changed, say in plain terms what the system does here: what a user does, what happens in response, and which behavior the change protects or alters. Name the code that does it only after the behavior is clear, and give the path where it helps the reviewer find it. This applies to tests, refactors, and tooling too: say what the test or the code exists to guarantee before saying how it now does so.

The Opening still comes first and says what the PR does. After it, give each paragraph one job, and put the paragraphs in the order a reader's questions arise:

1. How the system behaves today, and the behavior at stake.
2. What was wrong or missing, stated as a concrete consequence: what would go unnoticed, break, or be impossible. "The old test fabricated the completion frames itself, so it would still pass if production stopped sending them" says more than "the old coverage did not prove provenance".
3. What the change does about it, and why that closes the gap.

Don't lead with the new mechanism, and don't compress the three jobs into one dense paragraph. Define a term in the sentence that introduces it. If the description needs a word the reader hasn't met, such as "provenance" or "synthetic frame", replace it with what it means here, or explain it the first time it appears.

Prefer one concrete scenario walked through in order to a description of the general case. Keep a term's name fixed once you introduce it. For prose, follow the harness's writing guidance, such as `better-writing` or `orient-me`, when it is available.

## Check before delivering

- From the description alone, could a reviewer answer the five questions? If not, fix that first.
- Read the first paragraph as someone who has never seen this code. Can they say what the system does and what behavior is at stake before the change is mentioned? If the first paragraph describes the new mechanism, rewrite it.
- Delete each sentence the diff already says or that the reviewer wouldn't miss.
- Remove every reference a reviewer can't open: internal trackers, local issues, review or planning tools, or records the harness keeps.
- Count the body's words (`tail -n +2 <draft> | wc -w`) against the budget and cut in place until it fits. Don't leave it over budget and report the overage.

## Deliver

The draft's first line is `# <title>` and the body follows. The title is under 70 characters and states the outcome for the reader, not the mechanism that produces it. Keep each Markdown paragraph and list item on one source line, because GitHub renders every newline in a PR body. Use plain ASCII.

Save the paste-ready draft as a file. When the user names a path, use it. Otherwise use a scratch location the project already ignores, such as a notes or plans directory, and name the file after the branch (`pr-draft-<branch>.md`, with `/` replaced by `-`) or after the plan the work implemented. When no ignored location is evident, ask the user where to save the draft.

To revise an existing PR, read its current body, for example with `gh pr view --json body`, keep what is accurate and anything the author added by hand, such as screenshots or checklists, and save the revision as a new draft. A requested rewrite of a named draft file edits that file in place.

The description goes public only through the operator. The operator reviews the draft and approves it before it is posted or published. When the workflow has you create the PR yourself, present the draft for approval first and post it only once the operator has approved it.

Reply with the draft path and a short digest of any material uncertainty, such as a decision whose reason the sources didn't support. For a visible UI change, remind the user to add a screenshot or recording. Never post, publish, commit, or change code as part of drafting.
