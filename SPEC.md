# Product specification for the macOS decision map and build board

**Status** — Approved for implementation. The user approved version `3f8a4ab`, including the visual style.

## Purpose

Developers need to make product decisions before a coding agent can act on them. The app turns these decisions into a visible map that developers can explore in any order. It uses the answers to draft a specification. The developer approves that specification and uses the board to start a local Codex run.

## First release

The first release is a macOS desktop app for one developer at a time. The Mac stores the decision maps, specifications, and board. Teammates review the approved specification and the code in GitHub. Cloud runs and shared maps are possible later additions.

## Example workflow

1. Double-click the blank canvas and enter **Share files by link**.
2. Open **Who can open a shared file?** and select **Invited people only**. Explore any other branch when you are ready.
3. Answer the required questions, then select **Draft spec**. Review the proposed answers that affect important decisions.
4. If something needs to change, open its question from the draft and edit the answer on the map. Approve the updated specification.
5. Drag the approved card to **In progress**. Codex makes the changes and the app opens a GitHub pull request.
6. Open the pull request from **Testing**. Review and merge it in GitHub. Move the card to **Complete** after the app confirms the merge.

## ChatGPT sign-in

- Let the developer sign in with ChatGPT to authorize eligible requests under their plan. The first version uses this sign-in for Codex.
- Use Codex to generate the main questions, follow-up questions, suggested answers, and draft specifications. Codex changes project files only during a build from an approved specification.
- If sign-in expires or an AI request fails, show what happened. Keep the existing map and let the developer retry.

## Codex settings

- The user approved model and effort controls in the app. The initial settings are GPT-6.2 Sol and Low effort.
- Let the developer enter a different model ID and choose the reasoning effort. Let them use the local Codex defaults.
- Save the settings on the Mac. Use them for new question requests, drafts, and builds.
- Save the model and effort with each new build. A standard retry uses the build's saved settings.
- If Codex rejects the model or effort, show the error and keep the work. Let the developer explicitly retry a failed implementation with the current settings.

## Decision map

- Start with a blank canvas. Show the instruction **Double-click to add your idea**.
- A double-click on the blank canvas starts an idea at that point. After the developer enters the idea, the app adds main questions to its right.
- The user approved multiple starting ideas on one map. Double-click another blank part of the canvas to add an idea. Each idea has its own branches. All active branches share one draft and one required-question count. Wait for every idea to have main questions before drafting. Adding an idea marks an existing draft **Out of date**. Existing maps keep their original idea and answers.
- Lay out the map from left to right. Put each follow-up question to the right of its parent. Give branches room to spread up and down. Use curved lines to show which parent each question comes from.
- The developer can open any available question and move between branches in any order. The developer can pan and zoom the canvas. The map keeps the answers as the developer moves.
- Inside a closed question node, show only the question text. When the developer selects the node, it expands in place. It shows why the decision matters, suggested choices, and a text field for a custom answer. Make room for the expanded node so it does not cover other questions.
- An answer can add follow-up questions. A new node starts as part of its parent blob, then separates into its own blob. Keep the curved line between the two nodes.
- If the developer changes an answer, keep the earlier path and its answers. Restore that path if the developer selects the earlier answer again.
- The developer can move a large branch to a separate map. The first node of the branch becomes the root of that map. Keep a link at the branch location on the original map. The developer can open the branch map and return to the original map.

The map is the main area of the window. Use the first mockup as the reference for curved lines, soft blob shapes, and the question that expands in place. Use the second mockup as the reference for opening a specification while the map and board remain available. Keep the right sidebar in the same position in both views.

## Visual style

- Use a warm off-white canvas and dark charcoal text. Keep enough open space around the branches so the questions are easy to scan.
- Use a clean sans-serif typeface. Give question titles more weight than explanations and answer choices. Use the same typeface on the map, in the spec, and on the board.
- Use soft, irregular outlines for the nodes. Give branches muted lavender, sage, or peach fills. Use a related color for the connecting line. The question text and position identify each node.
- Keep the closed blobs compact. Let an open blob expand into a larger surface with space for the question, explanation, choices, and custom answer field.
- When a new question appears, stretch the parent outline toward it. Let the new blob separate and settle, with a curved line between the two nodes.
- Use light surfaces and thin borders for the spec panel and the right sidebar. Use compact cards and clear section headings so the map remains the main part of the window.
- Show statuses with text, such as **Draft**, **Approved spec**, and **Review requested**. Use color to support these labels.

The mockups set the visual direction. The exact color values, font, and animation duration can be set during implementation.

The user approved idle motion for the closed blobs. Make each closed blob drift a short distance and slowly change its outline. Move the ends of the curved lines with their blobs. Hold a blob still while the developer hovers over it or opens it. Turn off idle motion when macOS Reduce Motion is on.

## Canvas controls and decision queue

The user approved these canvas and decision entry changes.

- Pan the canvas with a two-finger scroll in either direction. Pinch to zoom. A two-finger pan continues when the pointer crosses a blob. Start a scroll inside the choices list to move through its choices.
- Give required questions a red outline. Make the full closed blob open the question when clicked.
- Animate changes to blobs and their connecting lines. Respect the macOS Reduce Motion setting.
- Use outlined rectangular buttons for choices. Highlight the selected answer.
- Save each answer immediately. Queue follow-up requests in order while Codex is busy. Use the latest choice if the developer changes a queued answer. Keep the answer and offer a retry if the request fails.

## Draft and approval

- Codex chooses a small set of required questions for each map. Show which questions are required and why. The developer must answer them before **Draft spec** becomes available.
- Show how many required questions the developer has answered. If a decision changes which questions apply, update the count for the active paths.
- When the developer selects **Draft spec**, the app proposes answers for questions still open on the active paths. Show the proposed answers on the map and mark them **Suggested by AI**.
- Ask the developer to confirm proposals that affect access, data, cost, or core behavior. Approval of the full specification also accepts the other proposals.
- The specification uses the active paths. To change a decision, open its question from the draft and edit the answer on the map. After a change, select **Update draft** to use the current answers.
- The draft describes the purpose, the required behavior, and how to check that the change works. Link requirements that come from map decisions to the related questions.
- The developer must approve the complete specification before the board can start Codex. If the developer edits an approved decision, require approval of the revised specification before it can start a build.

## Branch readiness and draft updates

The user approved limits on follow-up questions and manual draft updates.

- Ask a follow-up only if the answer can change what gets built or how it is tested. Stop when the branch has enough information for a specification.
- For broad ideas, allow one layer of follow-up questions below each main question. Allow up to three layers on a branch when the original idea explicitly asks for that level of detail. Moving a branch to a separate map keeps its limit.
- Keep one current draft per map. Generate it only when the developer selects **Draft spec** or **Update draft**. Keep the previous draft visible after a change and mark it **Out of date**. Require a current approved draft before starting a build.
- If the developer changes an active answer while Codex generates a draft, discard that response. Wait for the developer to request a new draft.

## Board and local runs

Show the board in a vertical sidebar on the right. The table gives the sections in order from top to bottom. Select a card to open its map and specification.

| Section | What the card shows | When the card moves |
| --- | --- | --- |
| **Created specs** | Draft or approved status | Drag an approved card to **In progress** to start Codex. |
| **In progress** | The current run status or the step that failed | The app moves the card to **Testing** when GitHub confirms that the pull request exists. |
| **Testing** | The pull request link, review status, and GitHub check results | Drag the card to **Complete** after GitHub confirms the merge. |
| **Complete** | Work the developer marked complete | The section stays collapsed until the developer opens it. |

- Before the first build for a project, let the developer select its local Git directory and confirm the GitHub repository and target branch.
- Give each Codex run a separate Git working directory, its own branch, and a copy of the approved specification.
- When Codex finishes the changes, push the branch to GitHub and open a pull request. Include the approved specification in the pull request description. Move the card to **Testing** when GitHub confirms that the pull request exists.
- If a run fails, keep its files and branch. Keep the card in **In progress** and show which step failed. Let the developer retry that step. If only the GitHub step failed, use the existing changes for the retry.
- If a reviewer requests changes, keep the card in **Testing**. The team reviews and merges the pull request in GitHub.

## Acceptance checks

- Open Codex settings. Verify that GPT-6.2 Sol and Low are selected initially.
- Change the model and effort. Reopen the app and verify that the settings apply to new Codex requests.
- Change the settings after a build fails. Verify that a standard retry keeps the saved settings. Verify that an explicit retry with current settings uses the new choice.
- Sign in with an eligible ChatGPT account. Verify that Codex generates questions and drafts a specification. Verify that those actions leave the local project files unchanged.
- Cause an AI request to fail after answering questions. Verify that the app keeps the answers and offers a retry.
- Watch closed blobs at rest. Verify that they drift and change shape. Verify that the lines follow them. Hover over a blob and open it. Verify that it stays still. Turn on Reduce Motion and verify that idle drift stops.
- Pan with two fingers and pinch to zoom. Open a required blob by clicking its edge. Verify the red outline and rectangular choices.
- Answer several questions while Codex loads a follow-up. Verify that each answer saves immediately and Codex processes the queue in order. Change a queued answer and verify that Codex uses the latest choice.
- Double-click the blank canvas. Verify that the root appears at that point. Enter an idea and verify that the main questions appear to its right.
- Add a second starting idea. Verify that it appears at the selected point and gets its own questions. Verify that the required-question count and the shared draft include both ideas.
- Add follow-up questions on two branches. Verify that each appears to the right of its parent and has a curved line to it. Pan and zoom to reach another branch. Answer the questions in either order and verify that both answers remain on the map.
- Open a question node. Verify that it expands in place and that nearby questions stay visible. Write a custom answer and verify that the map saves it and can add a follow-up question.
- Change an earlier answer and then select it again. Verify that the app restores its answers. Verify that the other path does not affect the draft.
- Move a branch to a separate map. Open it from the original map and verify that its first node is the root and its decisions are available. Return to the original map.
- Answer the required questions and generate a draft. Verify that the map marks the proposed answers and that important proposals require confirmation.
- Answer a broad branch and a branch that asks for low-level detail. Verify that each stops when it is ready or reaches its limit.
- Change an answer while a draft request runs. Verify that the app waits for another request before it generates a draft.
- Open a requirement's question from the draft. Edit the answer on the map. Verify that the old draft stays visible and shows **Out of date**. Select **Update draft** and verify that it reflects the change.
- Try to start an unapproved draft or a revision of an approved specification. Verify that the app requires approval. Approve the specification and drag its card to **In progress**. Verify that Codex starts in a separate Git working directory on the developer's computer.
- Verify that a successful run opens a GitHub pull request that contains the approved specification. Verify that the card moves to **Testing** and shows the pull request link.
- Cause the GitHub step to fail after Codex finishes. Verify that the app keeps the changes and lets the developer retry the GitHub step.
- Request changes in GitHub. Verify that the card stays in **Testing** and shows the review status and check results.
- Try to move the card to **Complete** before the merge. Verify that the card stays in **Testing**. Merge in GitHub, move the card manually, and verify that it appears in **Complete**.
