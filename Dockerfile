FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
WORKDIR /app
RUN groupadd --gid 10001 depopulse && useradd --uid 10001 --gid 10001 --no-create-home depopulse
COPY requirements.lock ./
RUN python -m pip install -r requirements.lock
COPY pyproject.toml README.md ./
COPY depopulse ./depopulse
RUN python -m pip install --no-deps . && mkdir -p /app/data && chown 10001:10001 /app/data
USER 10001:10001
CMD ["python", "-m", "depopulse.bot"]
