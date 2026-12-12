import re

from hindsight_api.extensions.operation_validator import ValidationResult

MIN_SECTION_CHARS = 100
MIN_SUBSECTION_CHARS = 20
STRUCTURE_END_HEADINGS = ("guidelines", "series scope")


def split_sections(markdown, level):
    """Returns (heading, body) pairs of the headings of the given level, in order, ignoring headings inside code fences"""
    heading = re.compile(rf"{'#' * level} (.+?)\s*$")
    fence = re.compile(r"\s*(```|~~~)")
    sections = []
    in_fence = False
    for line in markdown.splitlines(keepends=True):
        if fence.match(line):
            in_fence = not in_fence
        match = None if in_fence else heading.match(line)
        if match:
            sections.append((match.group(1), []))
        elif sections:
            sections[-1][1].append(line)
    return [(name, "".join(body)) for name, body in sections]


def required_headings(source_query):
    """The sections the query asks for, without the ones it allows omitting"""
    headings = []
    for heading, body in split_sections(source_query, 2):
        if heading.strip().lower() in STRUCTURE_END_HEADINGS:
            break
        if "Omit this section" not in body:
            headings.append(heading.strip())
    return headings


def find_section(sections, heading):
    """The body of the section named heading, or starting with it ("Key Arguments and Themes")"""
    heading = heading.lower()
    return next(
        (body for name, body in sections.items() if name.startswith(heading)), None
    )


class Validator:
    async def validate_mental_model_candidate(self, ctx):
        required = required_headings(ctx.source_query)
        sections = {
            heading.strip().lower(): body
            for heading, body in split_sections(ctx.candidate_content, 2)
        }
        problems = []

        missing = [
            heading for heading in required if find_section(sections, heading) is None
        ]
        if missing:
            problems.append(
                "These required sections are missing: "
                + ", ".join(f"'## {heading}'" for heading in missing)
            )

        thin = [
            heading
            for heading in required
            if (body := find_section(sections, heading)) is not None
            and len(body.strip()) < MIN_SECTION_CHARS
            and not split_sections(body, 3)
        ]
        if thin:
            problems.append(
                "These sections are too short to be useful: "
                + ", ".join(f"'## {heading}'" for heading in thin)
            )

        empty = [
            heading
            for body in sections.values()
            for heading, subbody in split_sections(body, 3)
            if len(subbody.strip()) < MIN_SUBSECTION_CHARS
        ]
        if empty:
            problems.append(
                "These sub-headings have no content: "
                + ", ".join(f"'### {heading}'" for heading in empty)
            )

        if not problems:
            return ValidationResult.accept()

        return ValidationResult.reject(
            "The previous draft was rejected. "
            + " ".join(f"{problem}." for problem in problems)
            + " Retrieve more evidence if needed and write every section of the"
            " requested structure in full, each with substantive content grounded"
            " in the retrieved facts. Do not stop after the overview.",
            retry=True,
        )
