FROM python:3.11-slim

WORKDIR /app

# مكتبات نظام مطلوبة لـ librosa/soundfile
RUN apt-get update && apt-get install -y \
    libsndfile1 \
    ffmpeg \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .
COPY artifacts/ ./artifacts/
COPY static/ ./static/

EXPOSE 8080

# ✅ Cloud Run يحدد البورت عبر متغير بيئة PORT — لازم نقرأه بدل ما نثبته يدويًا
# محليًا (بدون Cloud Run) بيشتغل على 8080 افتراضيًا لو PORT مو محدد
CMD ["sh", "-c", "uvicorn app:app --host 0.0.0.0 --port ${PORT:-8080}"]
