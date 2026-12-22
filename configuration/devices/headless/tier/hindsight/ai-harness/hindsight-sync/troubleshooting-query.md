Write a troubleshooting guide for the project '{project}'.

Create a reference of failures that actually happened in this project, so the same failure can be diagnosed in one step next time.

Organize the guide into the following sections:

## Overview

Describe which areas of the project fail most often and why.

## Failures and Fixes

Give each failure its own `###` heading named after the symptom. Under it state the symptom as seen, the root cause, the fix that worked, and how the fix was verified.

## Diagnostics

List the commands, logs, files, and URLs that exposed causes, with what each one showed.

## Unresolved Problems

List problems with no confirmed fix, and what has been ruled out so far.

## Guidelines

- Use only information stated in the retained memories. Never invent details. Mark uncertain information and inferences as such.
- Prefer newer information. When a later memory corrects or supersedes an earlier one, report only the later one.
- Give the date (YYYY-MM-DD) of every incident, correction, or decision.
- Never reproduce passwords, tokens, API keys, or other credentials, even if a memory contains them; write "a credential" instead.
- Leave out sections that have no supporting information instead of filling them with guesses.
- Avoid repetition between sections. Each section should contribute something distinct.
- Use clear headings and well-organized prose.
- Include only failures that were actually observed, not hypothetical ones.
