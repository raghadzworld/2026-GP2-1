"""
Nabeeh Sound Event Classifier — FastAPI Server (v3: trained with watch recordings)
================================================
v3 changes vs v2-test (everything else is identical):
  - Loads event_classifier_v3_watch.keras + export_metadata_v3.json (MODEL_FILE / METADATA_FILE env vars).
  - "Too quiet" check: chunks with RMS < MIN_RMS (default 0.003, same as training) return na
    instead of being boosted to -20 LUFS and classified. Set MIN_RMS=0 to turn it off.
  - knock-vs-na sequence model is ON in this copy (nabeeh_api_v3_watch_seq).
    Set USE_TEMPORAL_MODEL=0 to turn it off.

يغلّف موديل event_classifier_v2.keras + YAMNet بخط استدلال كامل
(نافذتين للأذان/تلاوة + threshold مخصص لـ fire_alarm) خلف API بسيط.

تشغيل محلي:
    uvicorn app:app --host 0.0.0.0 --port 8000 --reload

اختبار سريع:
    curl -X POST "http://localhost:8000/predict" -F "file=@sample.wav"
"""

import io
import os
import json
import warnings
from pathlib import Path

import numpy as np
import librosa
import pyloudnorm as pyln
import tensorflow as tf
import tensorflow_hub as hub
from fastapi import FastAPI, File, UploadFile, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, HTMLResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

warnings.filterwarnings("ignore")

# ============================================================================
# 1) الإعدادات والمسارات — عدّل هذي المسارات حسب مكان ملفاتك
# ============================================================================

ARTIFACTS_DIR = Path("./artifacts")  # حط هنا فولدر فيه: event_classifier_v2.keras + export_metadata_v2.json
MODEL_PATH = ARTIFACTS_DIR / os.environ.get("MODEL_FILE", "event_classifier_v3_watch.keras")
TEMPORAL_MODEL_PATH = ARTIFACTS_DIR / "knock_vs_na_temporal.keras"  # ✅ الموديل التسلسلي الثاني (اختياري)
METADATA_PATH = ARTIFACTS_DIR / os.environ.get("METADATA_FILE", "export_metadata_v3.json")

# v3: same "too quiet" limit the model was trained and evaluated with (0 = no check, like v2-test)
MIN_RMS = float(os.environ.get("MIN_RMS", "0.003"))
# v3: the knock-vs-na sequence model was trained on v2 data and v3 was evaluated without it
USE_TEMPORAL_MODEL = os.environ.get("USE_TEMPORAL_MODEL", "1") == "1"   # this copy: ON by default

SR = 16000
MAX_UPLOAD_SECONDS = 30  # حماية بسيطة من ملفات ضخمة جدًا

# ============================================================================
# 2) تحميل الموديل والمعلومات (يصير مرة وحدة بس، وقت تشغيل السيرفر)
# ============================================================================

print("⏳ تحميل YAMNet...")
YAMNET_HANDLE = "https://tfhub.dev/google/yamnet/1"
yamnet_model = hub.load(YAMNET_HANDLE)

print("⏳ تحميل الموديل المُدرَّب...")
if not MODEL_PATH.exists():
    raise FileNotFoundError(
        f"ماكو موديل بـ {MODEL_PATH} — تأكد رفعت event_classifier_v2.keras بفولدر artifacts/"
    )
classifier_model = tf.keras.models.load_model(MODEL_PATH)

# ✅ الموديل التسلسلي الثاني (knock vs na) — اختياري، يشتغل بس لو الملف موجود
temporal_model = None
if USE_TEMPORAL_MODEL and TEMPORAL_MODEL_PATH.exists():
    print("⏳ تحميل الموديل التسلسلي (knock vs na)...")
    temporal_model = tf.keras.models.load_model(TEMPORAL_MODEL_PATH)
    print("✅ الموديل التسلسلي متوفر وشغّال")
else:
    print("⚠️ الموديل التسلسلي مطفّى (USE_TEMPORAL_MODEL=0) أو مو موجود — رح نشتغل بالموديل الأساسي بس")

print("⏳ تحميل الإعدادات (metadata)...")
if not METADATA_PATH.exists():
    raise FileNotFoundError(
        f"ماكو ملف إعدادات بـ {METADATA_PATH} — تأكد رفعت export_metadata_v2.json"
    )
with open(METADATA_PATH, "r", encoding="utf-8") as f:
    META = json.load(f)

LABEL_MAP = META["label_map"]
ID2LABEL = {v: k for k, v in LABEL_MAP.items()}
WINDOW_OVERRIDES = META["window_overrides"]
DEFAULT_THRESHOLD = META["default_confidence_threshold"]
FIRE_ALARM_THRESHOLD = META["fire_alarm_threshold"]
DEFAULT_WINDOW_SEC = META["window_sec"]
DEFAULT_HOP_SEC = META["hop_sec"]

AMBIGUOUS_PAIR = {"adhan", "quran_recitation"}

print("✅ كل شي جاهز — السيرفر يشتغل")


# ============================================================================
# 3) دوال معالجة الصوت (نفس منطق النوتبوك بالضبط)
# ============================================================================

def peak_normalize(y, eps=1e-9):
    peak = np.max(np.abs(y)) + eps
    return (y / peak).astype(np.float32)


def loudness_normalize(y, sr=SR, target_lufs=-20.0):
    try:
        meter = pyln.Meter(sr)
        loudness = meter.integrated_loudness(y)
        y_norm = pyln.normalize.loudness(y, loudness, target_lufs)
        return np.clip(y_norm, -1.0, 1.0).astype(np.float32)
    except Exception:
        return peak_normalize(y)


def trim_silence(y, top_db=30):
    yt, _ = librosa.effects.trim(y, top_db=top_db)
    return yt.astype(np.float32)


def ensure_min_length(y, min_len):
    if len(y) >= min_len:
        return y.astype(np.float32)
    return np.pad(y, (0, min_len - len(y)), mode="constant").astype(np.float32)


def sliding_windows(y, win_samples, hop_samples):
    y = ensure_min_length(y, win_samples)
    windows = []
    for start in range(0, max(1, len(y) - win_samples + 1), hop_samples):
        end = start + win_samples
        if end > len(y):
            break
        windows.append(y[start:end])
    if not windows:
        windows.append(y[:win_samples])
    return windows


def preprocess_waveform_bytes(audio_bytes: bytes):
    """يحمّل صوت من bytes (مباشرة من الرفع، بدون حفظ ملف على القرص)"""
    try:
        y, _ = librosa.load(io.BytesIO(audio_bytes), sr=SR, mono=True)
    except Exception as e:
        raise ValueError(f"تعذّر قراءة الملف الصوتي: {e}")

    if len(y) == 0 or not np.isfinite(y).all():
        raise ValueError("الملف الصوتي فاضي أو فيه قيم غير صالحة")

    max_len = int(MAX_UPLOAD_SECONDS * SR)
    y = y[:max_len]

    y = trim_silence(y, top_db=30)
    if len(y) < int(0.5 * SR):
        raise ValueError("الملف قصير جدًا بعد إزالة الصمت (أقل من نصف ثانية)")

    # v3: same "too quiet" check as training (CONFIG["min_rms"] in the notebook)
    rms = float(np.sqrt(np.mean(np.square(y)) + 1e-12))
    if rms < MIN_RMS:
        raise ValueError(f"too quiet (rms={rms:.4f} < {MIN_RMS})")

    y = loudness_normalize(y, sr=SR, target_lufs=-20.0)
    y = peak_normalize(y)
    return y.astype(np.float32)


def extract_embedding_for_window(window):
    _, embeddings, _ = yamnet_model(window)
    return tf.reduce_mean(embeddings, axis=0).numpy().astype(np.float32)


def run_prediction(y, window_sec, hop_sec):
    win_samples = int(window_sec * SR)
    hop_samples = int(hop_sec * SR)
    windows = sliding_windows(y, win_samples, hop_samples)
    embs = np.stack([extract_embedding_for_window(w) for w in windows], axis=0)
    probs = classifier_model.predict(embs, verbose=0)
    mean_probs = probs.mean(axis=0)
    pred_id = int(np.argmax(mean_probs))
    return ID2LABEL[pred_id], float(mean_probs[pred_id]), mean_probs, embs


# ✅ الحكم الثاني (الموديل التسلسلي) — يشتغل بس لما القرار الأول knock أو na بثقة متوسطة
MAX_SEQ_LEN = 20
TEMPORAL_REFINE_CONFIDENCE_CEILING = 0.85  # تحته بس نستدعي الحكم الثاني


def refine_knock_na_prediction(embs: np.ndarray, base_label: str, base_confidence: float):
    if temporal_model is None or base_label not in {"knock", "na"}:
        return base_label, base_confidence

    from tensorflow.keras.preprocessing.sequence import pad_sequences
    seq = pad_sequences([embs], maxlen=MAX_SEQ_LEN, dtype="float32", padding="post", truncating="post")

    prob_na = float(temporal_model.predict(seq, verbose=0)[0][0])  # تدريبه: 1=na, 0=knock
    refined_label = "na" if prob_na >= 0.5 else "knock"
    refined_confidence = prob_na if refined_label == "na" else (1 - prob_na)
    return refined_label, refined_confidence


def classify_audio(y: np.ndarray) -> dict:
    pred_label, confidence, mean_probs, embs = run_prediction(y, DEFAULT_WINDOW_SEC, DEFAULT_HOP_SEC)

    # نافذة أطول لتمييز أذان/تلاوة بدقة أعلى
    if pred_label in AMBIGUOUS_PAIR:
        cfg = WINDOW_OVERRIDES[pred_label]
        pred_label, confidence, mean_probs, embs = run_prediction(y, cfg["window_sec"], cfg["hop_sec"])

    # ✅ الحكم الثاني: لو القرار knock/na بثقة متوسطة، نراجعه بالموديل التسلسلي
    used_temporal_refine = False
    if pred_label in {"knock", "na"} and confidence < TEMPORAL_REFINE_CONFIDENCE_CEILING and temporal_model is not None:
        refined_label, refined_confidence = refine_knock_na_prediction(embs, pred_label, confidence)
        if refined_label != pred_label:
            used_temporal_refine = True
        pred_label, confidence = refined_label, refined_confidence

    fire_alarm_prob = float(mean_probs[LABEL_MAP["fire_alarm"]])
    fire_alarm_flag = fire_alarm_prob >= FIRE_ALARM_THRESHOLD

    threshold = FIRE_ALARM_THRESHOLD if pred_label == "fire_alarm" else DEFAULT_THRESHOLD
    final_label = pred_label if confidence >= threshold else "na"

    return {
        "label": final_label,
        "raw_predicted_label": pred_label,
        "confidence": round(confidence, 4),
        "fire_alarm_probability": round(fire_alarm_prob, 4),
        "fire_alarm_safety_flag": fire_alarm_flag,
        "used_temporal_refine": used_temporal_refine,  # ✅ للمقارنة: هل الحكم الثاني غيّر القرار؟
        "probabilities": {ID2LABEL[i]: round(float(p), 4) for i, p in enumerate(mean_probs)},
    }


# ============================================================================
# 4) FastAPI — التعريف والـ endpoints
# ============================================================================

app = FastAPI(
    title="Nabeeh Sound Event Classifier API — v3 (watch recordings) + sequence model",
    description="v3: موديل مدرّب على تسجيلات مايك الساعة + فحص الصوت الهادئ — للمقارنة مع v2-test",
    version="3.0.0",
)


# ✅ CORS — يسمح لأي صفحة HTML (حتى لو مفتوحة كملف محلي file://) تتصل بالسيرفر
# ملاحظة أمان: allow_origins=["*"] مناسب للتطوير/الاختبار المحلي فقط.
# وقت النشر الفعلي، حدّدي بس نطاق موقعك بدل "*"
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


class PredictionResponse(BaseModel):
    label: str
    raw_predicted_label: str
    confidence: float
    fire_alarm_probability: float
    fire_alarm_safety_flag: bool
    probabilities: dict


class StreamPredictionResponse(BaseModel):
    """رد مبسّط مخصص للاستماع المستمر — التطبيق يحتاج بس يعرف: نبلّغ المستخدم أو نكمل نسمع بصمت؟"""
    should_alert: bool
    label: str
    confidence: float
    fire_alarm_safety_flag: bool
    debug_reason: str = ""  # ⚠️ مؤقت للتشخيص فقط — يوضح سبب "na" الحقيقي


@app.get("/")
def root():
    return {
        "status": "ok",
        "model": f"Nabeeh Event Classifier ({MODEL_PATH.name})",
        "min_rms": MIN_RMS,
        "temporal_model": temporal_model is not None,
        "classes": list(LABEL_MAP.keys()),
        "pages": {
            "upload_demo": "/demo",
            "live_listening_demo": "/live",
        },
    }


@app.get("/health")
def health():
    return {"status": "healthy"}


# ============================================================================
# صفحات الواجهة — تُخدم مباشرة من نفس رابط السيرفر (محلي أو منشور)
# ============================================================================
STATIC_DIR = Path(__file__).parent / "static"


@app.get("/demo", response_class=HTMLResponse)
def demo_page():
    """صفحة رفع ملف واحد واختبار التصنيف يدويًا"""
    html_path = STATIC_DIR / "demo.html"
    if not html_path.exists():
        raise HTTPException(status_code=404, detail="ملف الواجهة demo.html مو موجود بفولدر static/")
    return html_path.read_text(encoding="utf-8")


@app.get("/live", response_class=HTMLResponse)
def live_page():
    """صفحة الاستماع الحي عبر المايك"""
    html_path = STATIC_DIR / "live.html"
    if not html_path.exists():
        raise HTTPException(status_code=404, detail="ملف الواجهة live.html مو موجود بفولدر static/")
    return html_path.read_text(encoding="utf-8")


@app.post("/predict", response_model=PredictionResponse)
async def predict(file: UploadFile = File(...)):
    allowed_types = {"audio/wav", "audio/x-wav", "audio/mpeg", "audio/mp4", "audio/x-m4a", "audio/flac"}
    if file.content_type and file.content_type not in allowed_types:
        # مو حاسمة (بعض المتصفحات ترسل content_type غير دقيق) — بس تحذير لوجي فقط
        pass

    audio_bytes = await file.read()
    if len(audio_bytes) == 0:
        raise HTTPException(status_code=400, detail="الملف المرفوع فاضي")

    try:
        y = preprocess_waveform_bytes(audio_bytes)
        result = classify_audio(y)
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"خطأ داخلي أثناء التصنيف: {e}")

    return JSONResponse(content=result)


# ============================================================================
# 5) Endpoint الاستماع المستمر (Streaming) — للسيناريو الفعلي للتطبيق:
#    المايك يفضل شغّال (ساعة/ساعتين/24 ساعة)، والتطبيق يرسل مقاطع صغيرة
#    بشكل متكرر (كل 3-4 ثواني تقريبًا) لهذا الـ endpoint.
# ============================================================================

MIN_CHUNK_SECONDS = 1.5   # أقل من كذا، دقة التصنيف تضعف (خصوصًا أذان/تلاوة يحتاجون سياق أطول)
RECOMMENDED_CHUNK_SECONDS = 3.0  # الطول الموصى فيه لكل مقطع يرسله التطبيق


@app.post("/predict_stream", response_model=StreamPredictionResponse)
async def predict_stream(file: UploadFile = File(...)):
    """
    مخصص للاستماع المستمر: التطبيق يرسل مقطع صوت قصير (٣-٤ ثواني موصى فيها) بشكل متكرر.

    السلوك المتوقع من طرف التطبيق:
    - should_alert = false  → الصوت "na" أو غير مهم (نباح كلب، ضجيج عام...) → استمر بالاستماع بصمت
    - should_alert = true   → صوت من الفئات المهمة (جرس، طرق، بكاء، حريق، أذان، تلاوة) → نبّه المستخدم
    - fire_alarm_safety_flag = true → نبّه فورًا بغض النظر عن should_alert (أولوية أمان قصوى)
    """
    audio_bytes = await file.read()
    if len(audio_bytes) == 0:
        raise HTTPException(status_code=400, detail="المقطع المرسل فاضي")

    try:
        y = preprocess_waveform_bytes(audio_bytes)

        chunk_duration = len(y) / SR
        if chunk_duration < MIN_CHUNK_SECONDS:
            return JSONResponse(content={
                "should_alert": False,
                "label": "na",
                "confidence": 0.0,
                "fire_alarm_safety_flag": False,
                "debug_reason": f"chunk too short ({chunk_duration:.2f}s)",
            })

        result = classify_audio(y)

    except ValueError as e:
        # ⚠️ مؤقت: نرجع السبب الحقيقي بدل ما نخفيه — يساعد نشخّص المشكلة
        return JSONResponse(content={
            "should_alert": False,
            "label": "na",
            "confidence": 0.0,
            "fire_alarm_safety_flag": False,
            "debug_reason": f"preprocessing failed: {str(e)}",
        })
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"خطأ داخلي أثناء التصنيف: {e}")

    return JSONResponse(content={
        "should_alert": result["label"] != "na",
        "label": result["label"],
        "confidence": result["confidence"],
        "fire_alarm_safety_flag": result["fire_alarm_safety_flag"],
        "debug_reason": f"classified normally, raw={result['raw_predicted_label']}, conf={result['confidence']:.3f}",
    })


if __name__ == "__main__":
    import uvicorn
    uvicorn.run("app:app", host="0.0.0.0", port=8000, reload=True)
