import importlib.util
import json
import os

from hindsight_api.extensions.operation_validator import (
    OperationValidatorExtension,
    ValidationResult,
)


def load_validator(bank, path):
    spec = importlib.util.spec_from_file_location(f"bank_validator_{bank}", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.Validator()


class BankValidators(OperationValidatorExtension):
    """Hindsight loads a single validator, so this hands each bank's mental model drafts to the Validator class of the file configured for it"""

    def __init__(self, config):
        super().__init__(config)
        self.validators = {
            bank: load_validator(bank, path)
            for bank, path in json.loads(config["banks"]).items()
        }

    async def validate_retain(self, ctx):
        return ValidationResult.accept()

    async def validate_recall(self, ctx):
        return ValidationResult.accept()

    async def validate_reflect(self, ctx):
        return ValidationResult.accept()

    async def validate_mental_model_candidate(self, ctx):
        validator = self.validators.get(ctx.bank_id)

        if validator is None:
            return ValidationResult.accept()

        return await validator.validate_mental_model_candidate(ctx)
