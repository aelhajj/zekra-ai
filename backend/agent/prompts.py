"""Prompt loading — renders Jinja2 templates with LangChain prompt types."""

from pathlib import Path
from typing import Any

from jinja2 import Template
from langchain_core.messages import SystemMessage

PROMPTS_DIR = Path(__file__).parent / "prompts"


def load_system_prompt(template_name: str = "system", **kwargs: Any) -> SystemMessage:
    """Load and render a Jinja2 template as a SystemMessage.

    Args:
        template_name: Name of the template file (without .jinja2 extension).
        **kwargs: Template variables passed to Jinja2 render.
    """
    template_path = PROMPTS_DIR / f"{template_name}.jinja2"
    rendered = Template(template_path.read_text()).render(**kwargs)
    return SystemMessage(content=rendered)
