from hindsight_api.extensions.operation_validator import (
    OperationValidatorExtension,
    ValidationResult,
)

from hindsight_common.markdown import structure_problems


class StructureValidator(OperationValidatorExtension):
    async def validate_retain(self, ctx):
        return ValidationResult.accept()

    async def validate_recall(self, ctx):
        return ValidationResult.accept()

    async def validate_reflect(self, ctx):
        return ValidationResult.accept()

    async def validate_mental_model_candidate(self, ctx):
        problems = structure_problems(ctx.source_query, ctx.candidate_content)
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
