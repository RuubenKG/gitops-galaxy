# Backend: FastAPI app served by uvicorn on port 3000.
# The application source is BAKED INTO the image (no ConfigMap source mounts),
# so the image tag alone fully determines what runs - which is what makes
# ArgoCD Image Updater's semver tracking meaningful.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY main.py ./

# Run as a non-root user (least privilege; also keeps Trivy findings down).
RUN useradd --uid 10001 --create-home appuser
USER 10001

EXPOSE 3000

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "3000"]
