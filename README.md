# Software Factory

Software Factory is a native macOS app for exploring a product idea, approving a specification, and tracking a local Codex build in GitHub.

## Run on a Mac

- Use macOS 14 or later with Swift 5.10 or later.
- Install the [Codex CLI](https://developers.openai.com/codex/cli) and the [GitHub CLI](https://cli.github.com/).
- Run `gh auth login` for an account that can push branches and open pull requests in your project repository.
- Open this checkout in Terminal and run `swift run SoftwareFactory`.
- Select **Sign in with ChatGPT** in the app. Complete sign-in in your browser.

Open **Codex settings** in the toolbar to change the model ID and reasoning effort. The app starts with `gpt-6.2-sol` and Low. Use a model ID that your local Codex CLI and account support. Leave the model blank and select **Codex default** for effort to use your CLI settings.

Double-click the canvas to add an idea. Drag the canvas to pan. Pinch or use the zoom buttons to zoom. Select a question to open it. After you answer the required questions, select **Draft spec**.

Select a local checkout with a GitHub `origin` before the first build. Confirm the target branch. Drag an approved specification to **In progress**. The app keeps each build in its own Git working directory. It moves the card to **Testing** when GitHub confirms the pull request. Review and merge the pull request in GitHub, then drag the card to **Complete**.

The app stores maps and build files in `~/Library/Application Support/Software Factory`. Keep this directory if you need to retry a build.

## Checks

Run `swift test` for the decision map tests. Run `swift build` on a Mac to compile the app. Use the acceptance checks in [SPEC.md](SPEC.md) to test the interactive workflow.
