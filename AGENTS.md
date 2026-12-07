# Development procedure

Use an approved specification for each software change. A specification gives the required behavior and the checks that show that the software meets the requirements.

## Write the specification with the user

1. Describe the problem, who has the problem, and what the change must do.
2. Agree with the user on which requirements the change includes.
3. Ask the user to make decisions that have an important effect on behavior, data, cost, security, or future changes. Make routine decisions that stay within the agreed requirements.
4. Record the decisions, requirements, limits, and checks in the specification. Include error conditions where they apply.
5. Resolve open decisions that can change the requirements or checks. Give the user the complete specification and ask for explicit approval of that version.

## Ask for a decision

For each important decision, give the user this information:

- **Change** — Give a short description of what will change.
- **Effect** — Explain why the decision is important and who or what it affects.
- **Choices** — Give the available choices and the effect of each choice. If you recommend a choice, give the reason.
- **Question** — Ask the user which choice to use.

Record the answer in the specification. If the user gives an answer to one question, continue work on the specification. Get explicit approval for the complete specification before implementation.

## Get approval before implementation

- Before approval, discuss the requirements, examine relevant files, and write or revise the specification.
- Do not write or change implementation code, tests, or project configuration before the user explicitly approves the complete specification. This rule also applies to prototypes, project setup, and dependency installation.
- After approval, record which version the user approved. Implement the required behavior and do the checks in the specification.
- If a proposed change affects an approved requirement or check, stop the affected work. Explain the change, update the specification with the user, and get approval for the revision before you continue that work.
- Report the results of the checks. Identify each check that you could not do or that failed.

## Use Simplified Technical English

Use ASD-STE100 Simplified Technical English for all explanations to the user. This includes questions, specifications, progress reports, and final reports.

- Use words with the meanings and parts of speech given in the ASD-STE100 dictionary. Use technical names and technical verbs as permitted by the standard.
- Use the same term each time you refer to the same item. Explain technical terms that the reader may not know.
- Use short sentences and active voice. Use a list when it makes the information easier to read.
- Use a maximum of 20 words in a procedural sentence and 25 words in a descriptive sentence. Give one instruction in each procedural sentence.

[ASD-STE100 Simplified Technical English, Issue 9](https://www.asd-ste100.org/assets/files/ASD-STE100_ISSUE9.pdf)
