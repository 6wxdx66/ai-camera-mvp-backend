"""AI 拍照相机 MVP 后端（单文件版）。

安装依赖：
    pip install fastapi "uvicorn[standard]" python-multipart

启动：
    python -m uvicorn main:app --host 0.0.0.0 --port 8000

接口文档：
    http://127.0.0.1:8000/docs
"""

from __future__ import annotations

import random
import time
import uuid
from typing import Literal

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

# Mock 推理延迟，模拟真实 AI 大约 150ms 的耗时。
MOCK_DELAY_SECONDS = 0.15

# 图片 Base64 的安全上限，避免一次传太大的内容。
MAX_BASE64_CHARS = 8_000_000


class AnalyzeRequest(BaseModel):
    """分析请求。

    当前是 Mock，不读取图片像素，所以 image_base64 可以为空。
    真正接 AI 时，再在这里解码图片。
    """

    image_base64: str = Field(
        default="",
        description="照片的 Base64 字符串，当前可以为空。",
    )


class ExplanationCard(BaseModel):
    """前端可以展开/收起的解释卡片。"""

    title: str
    summary: str
    detail_content: str


class MainSubjectBox(BaseModel):
    """主体框，坐标范围为 0~1，前端乘以画面宽高即可绘制。"""

    x: float
    y: float
    w: float
    h: float


class AnalyzeResponse(BaseModel):
    """一次分析返回的全部数据。"""

    request_id: str
    scene_type: Literal["portrait", "landscape", "food"]
    scene_label: str
    recommended_filters: list[str]
    composition_score: int
    score_label: str
    lighting_tips: list[str]
    composition_tips: list[str]
    explanation_card: ExplanationCard
    main_subject_box: MainSubjectBox
    processing_time_ms: int
    mock: bool = True


# 三组假数据：人像、风景、美食。
# 每次请求会随机抽一组，评分也会随机生成 0~100。
SCENARIOS = [
    {
        "scene_type": "portrait",
        "scene_label": "人像",
        "recommended_filters": ["portrait_soft_glow", "portrait_warm"],
        "lighting_tips": [
            "当前逆光：背景比人脸亮，脸容易发黑。请让模特面向窗户或光源。",
            "如果必须保留逆光，轻点人脸测光，并提高 0.3~0.7EV。",
        ],
        "composition_tips": [
            "人物偏左。请向右移动半步，把眼睛放在右侧三分线交点。",
            "镜头略低。把手机抬到与眼睛平齐，脸型会更自然。",
        ],
        "explanation_card": {
            "title": "逆光人像：先保住脸，再保留氛围",
            "summary": "逆光不是越亮越好，先让脸部有细节，再用轮廓光讲氛围。",
            "detail_content": (
                "逆光时，背景亮度通常比人脸高很多，相机的自动测光会被亮背景"
                "带走，导致人脸欠曝。最稳的做法是让模特面向光源，或让光从"
                "45° 侧前方照到脸上。如果追求发丝光，可以保留逆光，但一定"
                "要对脸部测光并适当加曝光。先保证眼睛和皮肤有细节，再考虑"
                "背景的高光氛围。"
            ),
        },
        "main_subject_box": {"x": 0.22, "y": 0.18, "w": 0.36, "h": 0.64},
    },
    {
        "scene_type": "landscape",
        "scene_label": "风景",
        "recommended_filters": ["landscape_vivid", "landscape_clear"],
        "lighting_tips": [
            "天空比地面亮很多，直接拍容易天空死白。请对天空测光，"
            "再降低 0.3~0.7EV。",
            "当前是侧逆光，山体阴影偏重。可以等到日落前 30 分钟，"
            "光线会更柔和。",
        ],
        "composition_tips": [
            "地平线向右倾斜约 4°。请保持手机水平，用网格线对齐地平线。",
            "地平线接近画面正中。把地平线放到下三分之一，天空会更有层次。",
        ],
        "explanation_card": {
            "title": "水平线：风景照的稳定器",
            "summary": "风景照里，地平线先要平，再谈三分法。",
            "detail_content": (
                "人眼对水平线非常敏感，哪怕只有 2° 的倾斜，也会让画面像要"
                "滑下去。拍摄风景时先打开网格线，让地平线贴住一条横线，"
                "再决定把它放在画面的哪个高度。地平线居中会平均分割画面，"
                "容易呆板；放在下三分之一，天空更开阔；放在上三分之一，"
                "地面细节更多。先校正水平，再做取舍。"
            ),
        },
        "main_subject_box": {"x": 0.06, "y": 0.30, "w": 0.88, "h": 0.50},
    },
    {
        "scene_type": "food",
        "scene_label": "美食",
        "recommended_filters": ["food_warm", "food_bright"],
        "lighting_tips": [
            "当前是顶光：食物下方阴影重，酱汁和油面反光强。"
            "请把餐桌移到窗边，用 45° 侧光拍摄。",
            "如果只能坐原位，用白纸或餐巾在阴影一侧补光，"
            "不要直接开手机闪光灯。",
        ],
        "composition_tips": [
            "盘子居中且贴边，画面有点挤。改用 45° 俯拍，"
            "并在前景留出 1/3 桌面。",
            "画面里纸巾和手机抢视线。先移走杂物，让主食成为唯一视觉中心。",
        ],
        "explanation_card": {
            "title": "45° 侧光：让食物有立体感",
            "summary": "顶光拍扁，侧光拍出纹理和体积。",
            "detail_content": (
                "食物摄影最怕正上方硬光，阴影会压在盘子下面，食材看起来"
                "干瘪。窗边的侧光会让食物表面形成明暗过渡，酱汁有高光，"
                "边缘有阴影，体积感就出来了。拍摄时让光从 45° 侧前方来，"
                "再在暗部放一张白纸补光，阴影不会死黑。角度上，45° 俯拍"
                "比完全俯拍更接近人坐在餐桌前的视角。"
            ),
        },
        "main_subject_box": {"x": 0.20, "y": 0.28, "w": 0.60, "h": 0.52},
    },
]


def get_score_label(score: int) -> str:
    """把分数翻译成适合直接显示的中文。"""
    if score >= 85:
        return "构图很稳"
    if score >= 70:
        return "整体不错"
    if score >= 55:
        return "还有提升空间"
    return "建议先调整"


def build_legacy_result(scene: str = "portrait") -> dict:
    """生成旧版 Flutter App 能识别的返回结构。

    旧 App 调用的是 /api/analyze（multipart 上传），字段是 score、
    issues、suggestions、overlay 这一套。这个函数只用于兼容旧客户端，
    新客户端请使用 /api/v1/analyze。
    """
    result = build_result(scene)
    box = result.main_subject_box

    return {
        "session_id": result.request_id,
        "scene": result.scene_type,
        "scene_label": result.scene_label,
        "score": result.composition_score,
        "issues": [
            {
                "code": "lighting",
                "level": "medium",
                "title": "光线建议",
                "detail": result.lighting_tips[0],
                "source": "local",
            },
            {
                "code": "composition",
                "level": "medium",
                "title": "构图建议",
                "detail": result.composition_tips[0],
                "source": "local",
            },
        ],
        "suggestions": [
            {
                "action": "adjust_lighting",
                "text": result.lighting_tips[0],
                "priority": 1,
            },
            {
                "action": "adjust_composition",
                "text": result.composition_tips[0],
                "priority": 2,
            },
        ],
        "metrics": {
            "brightness": 118.0,
            "contrast": 42.0,
            "sharpness": 180.0,
            "horizon_angle": 0.0,
            "face_ratio": round(box.w * box.h, 3),
            "subject_x": round(box.x + box.w / 2, 3),
            "subject_y": round(box.y + box.h / 2, 3),
            "headroom": box.y,
            "backlight": 0.0,
        },
        "overlay": {
            "image_width": 1000,
            "image_height": 1000,
            "face": {"x": box.x, "y": box.y, "w": box.w, "h": box.h},
            "thirds": True,
            "horizon_angle": 0.0,
        },
        "summary": result.score_label + "。" + result.composition_tips[0],
        "explanation": {
            "title": result.explanation_card.title,
            "summary": result.explanation_card.summary,
            "detail_content": result.explanation_card.detail_content,
        },
        "image_url": "",
        "mode": "mock",
    }


def build_result(scene: str | None = None) -> AnalyzeResponse:
    """生成一份 Mock 结果；传 scene 时固定场景，不传则随机。"""
    started_at = time.perf_counter()

    # 模拟真实 AI 推理耗时，让客户端能测试加载状态。
    time.sleep(MOCK_DELAY_SECONDS)

    if scene is None:
        scenario = random.choice(SCENARIOS)
    else:
        scenario = next(
            (item for item in SCENARIOS if item["scene_type"] == scene),
            SCENARIOS[0],
        )
    score = random.randint(0, 100)
    elapsed_ms = max(1, round((time.perf_counter() - started_at) * 1000))

    return AnalyzeResponse(
        request_id=f"req_{uuid.uuid4().hex[:12]}",
        scene_type=scenario["scene_type"],
        scene_label=scenario["scene_label"],
        recommended_filters=scenario["recommended_filters"],
        composition_score=score,
        score_label=get_score_label(score),
        lighting_tips=scenario["lighting_tips"],
        composition_tips=scenario["composition_tips"],
        explanation_card=ExplanationCard(**scenario["explanation_card"]),
        main_subject_box=MainSubjectBox(**scenario["main_subject_box"]),
        processing_time_ms=elapsed_ms,
        mock=True,
    )


app = FastAPI(
    title="AI 拍照相机 MVP 后端",
    description=(
        "单文件 Mock 后端：场景识别、构图评分、光线/构图建议、"
        "可展开解释卡片。"
    ),
    version="1.0.0",
)

# 允许所有来源，方便 iOS 真机、模拟器和浏览器联调。
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["*"],
)


@app.get("/")
def home() -> dict[str, str]:
    """浏览器打开根路径时显示服务信息。"""
    return {
        "message": "服务已启动",
        "docs": "/docs",
        "demo": "/api/v1/analyze/demo",
        "health": "/api/v1/health",
    }


@app.get("/api/v1/health")
def health() -> dict[str, str]:
    """给手机或队友检查服务是否正常。"""
    return {"status": "ok", "mode": "mock"}


@app.get(
    "/api/v1/analyze/demo",
    response_model=AnalyzeResponse,
    summary="随机返回一份测试数据",
    tags=["分析"],
)
def demo() -> AnalyzeResponse:
    """浏览器测试专用：不传任何参数，直接返回随机结果。"""
    return build_result()


@app.post(
    "/api/v1/analyze",
    response_model=AnalyzeResponse,
    summary="分析一张照片",
    description=(
        "iOS 客户端调用这个接口。image_base64 可以传照片的 Base64；"
        "当前 Mock 不读取图片内容，所以为空也能返回随机测试数据。"
    ),
    tags=["分析"],
)
def analyze(payload: AnalyzeRequest | None = None) -> AnalyzeResponse:
    """分析照片。当前不解析像素，只返回 Mock 数据。"""
    if payload is not None and len(payload.image_base64) > MAX_BASE64_CHARS:
        raise HTTPException(
            status_code=413,
            detail="图片太大，请先在客户端压缩后再上传",
        )
    return build_result()


# ---------------------------------------------------------------------------
# 下面是旧版 Flutter App 的兼容接口。
# 旧 App 只认 /api/analyze 和 /api/compare，并且用 multipart 上传文件。
# 新客户端请优先使用 /api/v1/analyze。
# ---------------------------------------------------------------------------


@app.post("/api/analyze", include_in_schema=False)
async def legacy_analyze(
    file: UploadFile = File(...),
    scene: str = Form("portrait"),
) -> dict:
    """兼容旧版 Flutter App 的单图分析接口。"""
    _ = file  # 当前 Mock 不读取图片内容。
    return build_legacy_result(scene)


@app.post("/api/compare", include_in_schema=False)
async def legacy_compare(
    before: UploadFile = File(...),
    after: UploadFile = File(...),
) -> dict:
    """兼容旧版 Flutter App 的前后对比接口。"""
    _ = before, after
    score_before = random.randint(45, 85)
    score_after = min(100, score_before + random.randint(3, 15))
    return {
        "score_before": score_before,
        "score_after": score_after,
        "improvements": [
            "调整后主体更突出，画面更稳。",
            "光线更均匀，脸部细节更容易看清。",
        ],
        "image_url": "",
    }


if __name__ == "__main__":
    import uvicorn

    uvicorn.run("main:app", host="0.0.0.0", port=8000)
