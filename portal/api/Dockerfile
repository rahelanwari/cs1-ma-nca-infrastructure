# Test stage: the pipeline builds this first. When a test fails, nothing is deployed.
FROM python:3.12-slim AS test
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt "pytest>=8,<9" "ruff>=0.16,<0.17"
COPY . .
RUN ruff check . && pytest -q

# The image that runs in k3s
FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py lifecycle.py ./
RUN useradd --uid 10001 portal
USER 10001
CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "2", "app:app"]
