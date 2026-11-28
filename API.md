# API 文档

Base URL：

- 本机：`http://127.0.0.1:8000`
- 局域网：`http://<电脑IP>:8000`
- 公网隧道：`https://<随机子域>.lhr.life`

## 1. 健康检查

`GET /api/v1/health`

```json
{"status": "ok", "mode": "mock"}
```

## 2. 随机测试数据

`GET /api/v1/analyze/demo`

不需要任何参数，浏览器直接打开即可，每次刷新返回新的随机场景和分数。

## 3. 分析照片（新版）

`POST /api/v1/analyze`

`Content-Type: application/json`

```json
{
  "image_base64": "照片的 Base64；当前 Mock 可以为空"
}
```

响应字段：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `request_id` | string | 请求 ID |
| `scene_type` | string | `portrait` / `landscape` / `food` |
| `scene_label` | string | 中文场景名 |
| `recommended_filters` | string[] | 推荐滤镜 ID |
| `composition_score` | int | 0~100 |
| `score_label` | string | 评分文案 |
| `lighting_tips` | string[] | 光线建议 |
| `composition_tips` | string[] | 构图建议 |
| `explanation_card` | object | `title` / `summary` / `detail_content` |
| `main_subject_box` | object | `x, y, w, h`，归一化 0~1 |
| `processing_time_ms` | int | 服务端耗时 |
| `mock` | boolean | 是否 Mock |

## 4. 旧版 Flutter 兼容接口

### `POST /api/analyze`

`multipart/form-data`：

- `file`：图片文件
- `scene`：`portrait` / `landscape` / `food`，默认 `portrait`

返回旧版字段：`score`、`scene_label`、`issues`、`suggestions`、
`overlay`、`explanation` 等。其中 `explanation` 供客户端的解释卡片使用。

### `POST /api/compare`

`multipart/form-data`：

- `before`：调整前图片
- `after`：调整后图片

返回 `score_before`、`score_after`、`improvements`。

## 5. 错误码

| 状态码 | 场景 |
| --- | --- |
| 200 | 成功 |
| 413 | `image_base64` 超过 8,000,000 字符 |
| 422 | 请求字段格式错误 |
| 500 | 服务内部错误 |

## 6. CORS

开发阶段允许所有来源，`allow_credentials=False`。
上线前应改成明确的客户端域名。
