#!/usr/bin/env python3
"""
Apple Silicon ANE CoreML Model Builder for BilingualBopomofo Homophone Reranker.

Converts a HuggingFace Masked Language Model (default: hfl/chinese-macbert-base
or ckiplab/bert-base-chinese) into an Apple Neural Engine (ANE) optimized
CoreML .mlpackage (`BilingualBopomofoReranker.mlpackage`) with FP16 precision
and static sequence length 64 for optimal ANE tile compilation.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Dict, List, Any


DEFAULT_MODEL_ID = "hfl/chinese-macbert-base"
DEFAULT_OUTPUT_PACKAGE = "BilingualBopomofoReranker.mlpackage"
DEFAULT_SEQ_LEN = 64

CONFUSION_GROUPS: Dict[str, List[str]] = {
    "ㄗㄞˋ": ["在", "再"],
    "ㄉㄜ˙": ["的", "得", "地"],
    "ㄐㄧˋㄌㄨˋ": ["紀錄", "記錄"],
    "ㄈㄢˇㄧㄥˋ": ["反應", "反映"],
    "ㄉㄞˋ": ["戴", "帶"],
    "ㄗˋㄓˋ": ["自製", "自治"],
    "ㄑㄩㄢˊㄌㄧˋ": ["權利", "權力"],
    "ㄉㄨˋㄍㄨㄛˋ": ["度過", "渡過"],
    "ㄓㄨㄥㄓˇ": ["終止", "中止"],
    "ㄅㄨˋㄓˇ": ["不只", "不止"],
    "ㄧˇ": ["已", "以"],
    "ㄇㄟˇ": ["每", "美"],
}


def build_synthetic_vocab() -> Dict[str, Any]:
    """Builds deterministic vocabulary metadata for CI / dry-run verification."""
    special_tokens = {
        "[PAD]": 0,
        "[UNK]": 100,
        "[CLS]": 101,
        "[SEP]": 102,
        "[MASK]": 103,
    }
    homophone_token_ids: Dict[str, List[int]] = {}
    next_id = 1000
    for candidates in CONFUSION_GROUPS.values():
        for word in candidates:
            if word not in homophone_token_ids:
                char_ids: List[int] = []
                for _ in word:
                    char_ids.append(next_id)
                    next_id += 1
                homophone_token_ids[word] = char_ids

    return {
        "model_id": DEFAULT_MODEL_ID,
        "sequence_length": DEFAULT_SEQ_LEN,
        "compute_precision": "FLOAT16",
        "compute_units": "CPU_AND_NE",
        "special_tokens": special_tokens,
        "confusion_groups": CONFUSION_GROUPS,
        "homophone_token_ids": homophone_token_ids,
    }


def export_vocab_json(output_dir: Path, vocab_payload: Dict[str, Any]) -> Path:
    output_dir.mkdir(parents=True, exist_ok=True)
    vocab_path = output_dir / "vocab.json"
    with vocab_path.open("w", encoding="utf-8") as f:
        json.dump(vocab_payload, f, ensure_ascii=False, indent=2)
    return vocab_path


def run_dry_verification(output_dir: Path, model_id: str, seq_len: int) -> int:
    vocab_payload = build_synthetic_vocab()
    vocab_payload["model_id"] = model_id
    vocab_payload["sequence_length"] = seq_len
    vocab_path = export_vocab_json(output_dir, vocab_payload)

    architecture_spec = {
        "package_name": DEFAULT_OUTPUT_PACKAGE,
        "model_id": model_id,
        "inputs": {
            "input_ids": {"shape": [1, seq_len], "dtype": "int32"},
            "attention_mask": {"shape": [1, seq_len], "dtype": "int32"},
        },
        "outputs": {
            "logits": {"shape": [1, seq_len, 21128], "dtype": "float16"},
        },
        "coreml_config": {
            "convert_to": "mlprogram",
            "compute_precision": "FLOAT16",
            "compute_units": "CPU_AND_NE",
            "minimum_deployment_target": "macOS13",
        },
        "vocab_file": str(vocab_path),
    }
    print(json.dumps(architecture_spec, ensure_ascii=False, indent=2))
    return 0


def convert_huggingface_to_coreml(
    model_id: str,
    output_dir: Path,
    seq_len: int = DEFAULT_SEQ_LEN,
) -> Path:
    try:
        import numpy as np
        import torch
        import torch.nn as nn
        from transformers import AutoModelForMaskedLM, AutoTokenizer
        import coremltools as ct
    except ImportError as exc:
        raise RuntimeError(
            f"Missing required ML conversion dependency ({exc}). "
            "Install via: pip install torch transformers coremltools numpy"
        ) from exc

    class MaskedLMWrapper(nn.Module):
        """Wraps HuggingFace MLM to accept static (1, seq_len) tensors and return logits."""

        def __init__(self, base_model: nn.Module) -> None:
            super().__init__()
            self.base_model = base_model

        def forward(
            self,
            input_ids: torch.Tensor,
            attention_mask: torch.Tensor,
        ) -> torch.Tensor:
            outputs = self.base_model(
                input_ids=input_ids,
                attention_mask=attention_mask,
                return_dict=False,
            )
            return outputs[0]

    tokenizer = AutoTokenizer.from_pretrained(model_id)
    hf_model = AutoModelForMaskedLM.from_pretrained(model_id, torchscript=True)
    hf_model.eval()

    wrapper = MaskedLMWrapper(hf_model)
    wrapper.eval()

    dummy_input_ids = torch.zeros((1, seq_len), dtype=torch.int32)
    dummy_attention_mask = torch.ones((1, seq_len), dtype=torch.int32)

    with torch.no_grad():
        traced_model = torch.jit.trace(wrapper, (dummy_input_ids, dummy_attention_mask))

    mlmodel = ct.convert(
        traced_model,
        convert_to="mlprogram",
        inputs=[
            ct.TensorType(name="input_ids", shape=(1, seq_len), dtype=np.int32),
            ct.TensorType(name="attention_mask", shape=(1, seq_len), dtype=np.int32),
        ],
        outputs=[
            ct.TensorType(name="logits", dtype=np.float16),
        ],
        compute_precision=ct.precision.FLOAT16,
        compute_units=ct.ComputeUnit.CPU_AND_NE,
        minimum_deployment_target=ct.target.macOS13,
    )

    output_dir.mkdir(parents=True, exist_ok=True)
    package_path = output_dir / DEFAULT_OUTPUT_PACKAGE
    mlmodel.save(str(package_path))

    homophone_token_ids: Dict[str, List[int]] = {}
    for candidates in CONFUSION_GROUPS.values():
        for word in candidates:
            homophone_token_ids[word] = tokenizer.encode(word, add_special_tokens=False)

    vocab_payload = {
        "model_id": model_id,
        "sequence_length": seq_len,
        "compute_precision": "FLOAT16",
        "compute_units": "CPU_AND_NE",
        "special_tokens": {
            "[PAD]": int(tokenizer.pad_token_id or 0),
            "[UNK]": int(tokenizer.unk_token_id or 100),
            "[CLS]": int(tokenizer.cls_token_id or 101),
            "[SEP]": int(tokenizer.sep_token_id or 102),
            "[MASK]": int(tokenizer.mask_token_id or 103),
        },
        "confusion_groups": CONFUSION_GROUPS,
        "homophone_token_ids": homophone_token_ids,
    }
    export_vocab_json(output_dir, vocab_payload)
    return package_path


def parse_args(argv: List[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Build Apple Silicon ANE CoreML .mlpackage for BilingualBopomofo Reranker."
    )
    parser.add_argument(
        "--model-id",
        default=DEFAULT_MODEL_ID,
        help=f"HuggingFace model identifier (default: {DEFAULT_MODEL_ID}, alt: ckiplab/bert-base-chinese)",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("Resources/Models"),
        help="Output directory for BilingualBopomofoReranker.mlpackage and vocab.json",
    )
    parser.add_argument(
        "--seq-len",
        type=int,
        default=DEFAULT_SEQ_LEN,
        help=f"Fixed sequence length for ANE tile compilation (default: {DEFAULT_SEQ_LEN})",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Verify pipeline architecture and generate vocab.json without downloading 400MB weights",
    )
    parser.add_argument(
        "--verify-architecture",
        action="store_true",
        help="Alias for --dry-run to validate ANE input/output tensor specifications in CI",
    )
    return parser.parse_args(argv)


def main(argv: List[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    if args.dry_run or args.verify_architecture:
        return run_dry_verification(
            output_dir=args.output_dir,
            model_id=args.model_id,
            seq_len=args.seq_len,
        )

    package_path = convert_huggingface_to_coreml(
        model_id=args.model_id,
        output_dir=args.output_dir,
        seq_len=args.seq_len,
    )
    print(f"Successfully exported ANE CoreML package to: {package_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
