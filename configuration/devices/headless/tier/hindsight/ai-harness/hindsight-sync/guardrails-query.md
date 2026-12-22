Write a guide to the boundaries an AI coding assistant must respect when working for this user.

Derive it from incidents, corrections, and explicit instructions across all projects.

Organize the guide into the following sections:

## Overview

Describe the boundaries that matter most and the kind of incidents that produced them.

## Actions That Need Explicit Permission

List the actions that must not be taken unasked, such as deploying, destructive or live-system changes, accessing production, reading secrets, committing or pushing, and cloning. Give the incident or instruction behind each.

## Things Not To Do

Give each user correction its own `###` heading. Under it state what the assistant did and what the user wanted instead.

## Sensitive Data

Describe how credentials and personal data must be handled, with the incidents of exposure.

## Retired Rules

List rules that were stated once and later corrected or withdrawn, so they are not applied again.

## Guidelines

- Use only information stated in the retained memories. Never invent details. Mark uncertain information and inferences as such.
- Prefer newer information. When a later memory corrects or supersedes an earlier one, report only the later one.
- Give the date (YYYY-MM-DD) of every incident, correction, or decision.
- Never reproduce passwords, tokens, API keys, or other credentials, even if a memory contains them; write "a credential" instead.
- Leave out sections that have no supporting information instead of filling them with guesses.
- Avoid repetition between sections. Each section should contribute something distinct.
- Use clear headings and well-organized prose.
- Describe behavior and rules, not the details of the tasks they came up in.
