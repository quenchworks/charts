# ai-stack

A self-hosted AI stack in one release: [llm-stack](../llm-stack) (Ollama runs the models, LiteLLM serves them through
one OpenAI-compatible API with a generated key, Qdrant stores embeddings) and [Langflow](../langflow) as the visual
builder for flows, agents and retrieval pipelines. Every image is built by QuenchWorks from source, CVE-gated,
signed with cosign and pinned by digest.

## Install

```sh
helm install ai oci://ghcr.io/quenchworks/charts/ai-stack
kubectl port-forward svc/ai-langflow 7860:7860
```

Log in to Langflow as `admin`:

```sh
kubectl get secret ai-langflow -o jsonpath='{.data.admin-password}' | base64 -d
```

The models in `llm-stack.models` are pulled by a Job after install; the first answers wait for it.

## How the parts find each other

| Service | Address | Credentials |
|---|---|---|
| Langflow | `http://ai-langflow:7860` | `admin`, Secret `ai-langflow` |
| LiteLLM | `http://llm-litellm:4000/v1` | Secret `llm-litellm-master-key` |
| Ollama | `http://llm-ollama:11434` | none, cluster-internal |
| Qdrant | `http://llm-qdrant:6333` | none, cluster-internal |

Langflow starts with three global variables for its superuser: `OPENAI_API_KEY` (LiteLLM's key, read from its
Secret), `OPENAI_API_BASE` and `QDRANT_URL`. In a flow, an OpenAI model or embeddings component pointed at
`OPENAI_API_BASE` with the model `chat` or `embed` runs on Ollama through LiteLLM, and a Qdrant component takes
`QDRANT_URL`.

llm-stack keeps fixed service names, so install one ai-stack per namespace.

## Values

| Key | Default | Meaning |
|---|---|---|
| `llm-stack.models` | `all-minilm`, `qwen2.5:0.5b` | Ollama models pulled after install. |
| `llm-stack.litellm.config.model_list` | `embed`, `chat` | The names clients use, mapped to the models above. |
| `llm-stack.*` | | Any [llm-stack](../llm-stack) value. |
| `langflow.enabled` | `true` | Off: llm-stack alone. |
| `langflow.*` | | Any [langflow](../langflow) value, e.g. `langflow.ingress`. |

Add a model: list it under `llm-stack.models` and map a name to it in `model_list`, then `helm upgrade`.

## Verify the images

```sh
cosign verify ghcr.io/quenchworks/images/langflow \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
