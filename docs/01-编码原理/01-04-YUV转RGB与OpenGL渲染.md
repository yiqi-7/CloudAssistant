# YUV → RGB 与 OpenGL 渲染

> Phase 1 · 第 4 节 · 对应 Day 4
> 上一篇：[`01-03-H264码流结构.md`](01-03-H264码流结构.md) · 回目录：[`01-编码原理总览.md`](01-编码原理总览.md)

---

## 1. 问题的起点：解码出来的是 YUV，显示器要的是 RGB

H.264 解码输出的是 **YUV420P**，但显示器、GPU、Qt 的 `QPainter` 都只认 **RGB**。

所以必须做一次转换。转换有三种实现路径：

| 路径 | 做法 | 性能 | 本项目选择 |
|---|---|---|---|
| **CPU 转换** | `sws_scale` 转成 RGB 再画 | ⚠️ 4K 下 CPU 占满 | ❌ |
| **CPU 转 RGB 后上传** | 同上，再 `QImage` 显示 | ⚠️ 同上 + 上传带宽 4 字节/像素 | ❌ |
| **GPU 转换（shader）** | 上传 YUV 三平面纹理，在 fragment shader 里做矩阵运算 | ✅ 零 CPU 转换，GPU 并行 | ✅ |

**本项目用的是第三条**——这也是所有现代视频播放器的做法（VLC、mpv、PotPlayer）。

**为什么快**：3840×2160 = 829 万像素，每个像素要做 9 次乘加。CPU 串行做要几十毫秒，**GPU 上几万个核心并行做只要 0.5 毫秒**。

---

## 2. BT.601 标准系数

### 2.1 标准公式（回顾 §1.3）

```
R = Y                        + 1.402 · (Cr - 128)
G = Y - 0.344 · (Cb - 128) - 0.714 · (Cr - 128)
B = Y + 1.772 · (Cb - 128)
```

**注意 `- 128`**——因为 Cb/Cr 用 8bit 无符号存储时，中心值是 128（而不是 0）。

### 2.2 归一化后

如果 Y/Cb/Cr 已经归一化到 `[0.0, 1.0]`（OpenGL 纹理里 `R8_UNorm` 就是自动归一化的），那么：

```
Y'  = Y
Cb' = (Cb - 128) / 255 ≈ Cb - 0.5
Cr' = (Cr - 128) / 255 ≈ Cr - 0.5
```

**所以 shader 里减的 `0.5` 就是那个 128 的归一化形式**（128/255 = 0.50196，近似 0.5）。

---

## 3. 项目的 shader 实现

### 3.1 顶点着色器 `UI/brown/vertex.vsh`

```glsl
#version 330 core
layout (location = 0) in vec3 aPos;
layout (location = 1) in vec2 aTexCord;
out vec2 TexCord;

void main()
{
    gl_Position = vec4(aPos.x, -aPos.y, aPos.z, 1.0);   // ← 注意 -aPos.y
    TexCord = aTexCord;
}
```

**`-aPos.y` 的作用**：翻转 Y 轴。

**为什么需要翻转**：OpenGL 的纹理坐标原点在**左下角**，而视频帧的像素原点在**左上角**。如果不翻转，画面会**上下颠倒**。

**三种翻转方式**（本项目选了第一种）：
1. 顶点着色器里 `-y`（本项目的做法，最快）
2. 纹理坐标 `1.0 - TexCord.y`
3. 上传时翻转图像（`av_image_flip`，最慢）

### 3.2 片段着色器 `UI/brown/fragment.fsh`

```glsl
#version 330 core
in  vec2 TexCord;
uniform sampler2D tex_y;
uniform sampler2D tex_u;
uniform sampler2D tex_v;

void main()
{
    vec3 yuv;
    vec3 rgb;

    yuv.x = texture2D(tex_y, TexCord).r;
    yuv.y = texture2D(tex_u, TexCord).r - 0.5;   // ← U 中心化
    yuv.z = texture2D(tex_v, TexCord).r - 0.5;   // ← V 中心化

    rgb = mat3(1.0,      1.0,        1.0,
               0.0,     -0.39465,    2.03211,
               1.13983, -0.58060,    0.0) * yuv;

    gl_FragColor = vec4(rgb, 1.0);
}
```

### 3.3 矩阵逐项对照（**这是本节最重要的分析**）

**GLSL 的 `mat3` 是列主序**：

```glsl
mat3(a, b, c,    // 第 0 列 → 对应 yuv.x (= Y)
     d, e, f,    // 第 1 列 → 对应 yuv.y (= Cb/U)
     g, h, i)    // 第 2 列 → 对应 yuv.z (= Cr/V)
```

**`M * v` 时，结果是**：
```
R = a·yuv.x + d·yuv.y + g·yuv.z
G = b·yuv.x + e·yuv.y + h·yuv.z
B = c·yuv.x + f·yuv.y + i·yuv.z
```

代入本项目的数字：

| 行 | 输出 | 展开 | 标准 BT.601 | 对比 |
|---|---|---|---|---|
| a | **R** | `1.0·Y + 0.0·Cb + 1.13983·Cr` | `Y + 0·Cb + 1.402·Cr` | ⚠️ Cr 系数不同 |
| b | **G** | `1.0·Y + (-0.39465)·Cb + (-0.58060)·Cr` | `Y - 0.344·Cb - 0.714·Cr` | ⚠️ 两者都不同 |
| c | **B** | `1.0·Y + 2.03211·Cb + 0.0·Cr` | `Y + 1.772·Cb + 0·Cr` | ⚠️ Cb 系数不同 |

**为什么不一样？这两组系数分别对应什么？**

---

## 4. full-range vs limited-range（**核心概念**）

### 4.1 两套"YUV 范围"

YUV 有两种范围约定：

| 名称 | 别名 | Y 范围 | Cb/Cr 范围 | 用途 |
|---|---|---|---|---|
| **Limited / TV Range** | studio swing | `[16, 235]` | `[16, 240]` | **广播、SDI、MPEG 默认** |
| **Full / PC Range** | JPEG swing | `[0, 255]` | `[0, 255]` | **JPEG、屏幕录制、Web 视频** |

**为什么有限范围？** 历史上模拟信号需要保留"超黑/超白"余量（如复合视频的同步信号），所以把 16 以下和 235 以上的码值留给同步与溢出。

### 4.2 两组系数分别对应

| 系数 | 来源 | R←Cr | G←Cb | G←Cr | B←Cb |
|---|---|---|---|---|---|
| **BT.601 limited** | 标准广播 | 1.402 | -0.344 | -0.714 | 1.772 |
| **BT.601 full** | JPEG/Web | **1.13983** | **-0.39465** | **-0.58060** | **2.03211** |

**所以本项目选的是 full-range 这套系数。**

### 4.3 颜色不匹配会怎样

| 源 range | shader 假设 | 结果 |
|---|---|---|
| full | full | ✅ 正确（本项目的情况） |
| limited | limited | ✅ 正确 |
| **limited** | **full** | ⚠️ **对比度降低、发灰、黑不够黑、白不够白** |
| **full** | **limited** | ⚠️ **对比度过高、暗部死黑、高光溢出** |

**这就解释了"为什么有些视频播放时发灰"**——经典问题。

**为什么本项目是对的**：gdigrab 采集是屏幕内容，**屏幕是 full-range（0–255）**，所以解出来的 YUV 是 full-range，shader 用 full-range 系数匹配。

> **延伸**：ffmpeg 里 `-color_range` 参数（`tv`/`pc`）就是控制这个的。远程桌面产品通常要明确指定 `pc`（full range）。

---

## 5. 三平面纹理的映射

### 5.1 纹理分配

```cpp
void OpenGLRender::initTexYUV420P(AVFramePtr frame)
{
    // Y 平面：全分辨率，R8 单通道
    texY_ = new QOpenGLTexture(QOpenGLTexture::Target2D);
    texY_->setSize(frame->width, frame->height);
    texY_->setFormat(QOpenGLTexture::R8_UNorm);
    texY_->allocateStorage();

    // U 平面：宽高各半
    texU_ = new QOpenGLTexture(QOpenGLTexture::Target2D);
    texU_->setSize(frame->width / 2, frame->height / 2);
    texU_->setFormat(QOpenGLTexture::R8_UNorm);
    texU_->allocateStorage();

    // V 平面：宽高各半
    texV_ = new QOpenGLTexture(QOpenGLTexture::Target2D);
    texV_->setSize(frame->width / 2, frame->height / 2);
    texV_->setFormat(QOpenGLTexture::R8_UNorm);
    texV_->allocateStorage();
}
```

### 5.2 为什么用 3 张 R8 而不是 1 张 RGBA

| 方案 | 显存/像素 | 说明 |
|---|---|---|
| **YUV420P + 3×R8** | **1.5 字节** | 与内存布局**一一对应，零拷贝** |
| RGB24 | 3 字节 | 需要 CPU 转换（sws_scale） |
| RGBA8 | 4 字节 | 同上 |
| 单张 RGBA 存 YUV | 4 字节 | 需要重组，且浪费 alpha |

**核心优势**：
1. **零 CPU 转换**：`frame->data[0..2]` 直接就是三个平面，`glTexImage2D` 直接上传
2. **显存最少**：1.5 字节/像素，比 RGBA 省 62.5%
3. **GPU 采样高效**：R8 是最紧凑的原生纹理格式

### 5.3 stride 处理（`setRowLength`）

```cpp
void OpenGLRender::repaintTexYUV420P(AVFramePtr frame)
{
    options_.setImageHeight(frame->height);
    options_.setRowLength(frame->linesize[0]);      // ← 关键
    texY_->setData(QOpenGLTexture::Red, QOpenGLTexture::UInt8,
                   static_cast<const void*>(frame->data[0]), &options_);

    options_.setRowLength(frame->linesize[1]);
    texU_->setData(QOpenGLTexture::Red, QOpenGLTexture::UInt8,
                   static_cast<const void*>(frame->data[1]), &options_);

    options_.setRowLength(frame->linesize[2]);
    texV_->setData(QOpenGLTexture::Red, QOpenGLTexture::UInt8,
                   static_cast<const void*>(frame->data[2]), &options_);
}
```

**`setRowLength(linesize)`** 告诉 OpenGL："从 CPU 内存读取时，每行跨 `linesize` 个像素"（而不是 `width`）。

**这对应 §1（色彩空间）里讲的 `linesize >= width` 的 stride 问题**——如果这里错写成 `width`，GPU 会把填充字节当成有效像素，画面**斜切/错位**。

### 5.4 `setImageHeight` 的作用

```cpp
options_.setImageHeight(frame->height);
```

**它告诉 OpenGL："只读前 `height` 行，跳过后面的对齐填充"**。

对于 U/V 平面（高度是 `height/2`），这里传的是 `frame->height`（全高）——**看似错误，实际上 `QOpenGLPixelTransferOptions` 的 `imageHeight` 只在 `setData` 时对非 2D 纹理或三维数据有用**，对 `Target2D` 纹理影响有限。

**这是一个"看起来可疑但实际无害"的写法**——值得注意，但不用改。

---

## 6. 完整的渲染管线

### 6.1 初始化（只做一次）

```cpp
void OpenGLRender::initializeGL()
{
    initializeOpenGLFunctions();                    // 加载 OpenGL 函数指针

    program_ = new QOpenGLShaderProgram();
    program_->addShaderFromSourceFile(QOpenGLShader::Vertex,   ":/UI/brown/vertex.vsh");
    program_->addShaderFromSourceFile(QOpenGLShader::Fragment, ":/UI/brown/fragment.fsh");
    program_->link();

    program_->bind();
    program_->setUniformValue("tex_y", 0);          // YUV 三张纹理绑定到纹理单元 0/1/2
    program_->setUniformValue("tex_u", 1);
    program_->setUniformValue("tex_v", 2);

    // VAO / VBO / EBO
    glGenVertexArrays(1, &VAO);
    glGenBuffers(1, &VBO);
    glGenBuffers(1, &EBO);

    glBufferData(GL_ARRAY_BUFFER, sizeof(vertices), vertices, GL_STATIC_DRAW);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, sizeof(indices), indices, GL_STATIC_DRAW);

    glVertexAttribPointer(posAttr, 3, GL_FLOAT, GL_FALSE, 5*sizeof(GLfloat), nullptr);
    glVertexAttribPointer(texCord, 2, GL_FLOAT, GL_FALSE, 5*sizeof(GLfloat), ...);

    glClearColor(0.0f, 0.0f, 0.0f, 1.0f);          // 黑底（就是黑边的颜色）
}
```

### 6.2 每帧（热路径）

```cpp
void OpenGLRender::paintGL()
{
    glClear(GL_COLOR_BUFFER_BIT);

    // 1. 设置视口（只画在"有效区域"，避免拉伸）
    glViewport(m_pos.x(), m_pos.y(), m_zoomSize.width(), m_zoomSize.height());

    // 2. 绑定着色器
    program_->bind();

    // 3. 绑定三张纹理到纹理单元 0/1/2
    texY_->bind(0);
    texU_->bind(1);
    texV_->bind(2);

    // 4. 绘制（一个四边形，用两个三角形）
    glBindVertexArray(VAO);
    glDrawElements(GL_TRIANGLES, 6, GL_UNSIGNED_INT, nullptr);
}
```

### 6.3 等比缩放（letterbox）

```cpp
void OpenGLRender::resizeGL(int w, int h)
{
    // 计算显示区域大小（保持视频宽高比）
    if ((double(w)/h) < (double(m_size.width())/m_size.height()))
    {
        // 窗口更"窄"→ 以宽度为准，高度留黑边
        m_zoomSize.setWidth(w);
        m_zoomSize.setHeight((double(w)/m_size.width()) * m_size.height());
    }
    else
    {
        // 窗口更"宽"→ 以高度为准，宽度留黑边
        m_zoomSize.setHeight(h);
        m_zoomSize.setWidth((double(h)/m_size.height()) * m_size.width());
    }

    // 居中
    m_pos.setX((w - m_zoomSize.width()) / 2);
    m_pos.setY((h - m_zoomSize.height()) / 2);
}
```

**这就是"上下黑边"的来源**——Phase 0 的拉流截图里 1280×720 视频在 1296×759 窗口里上下留黑边，是**正确行为**，不是 bug。

---

## 7. 自测

### 题 1 ⭐ 基础：为什么减 0.5

**`fragment.fsh` 里 `yuv.y = texture2D(tex_u, TexCord).r - 0.5;` 这行为什么要减 0.5？**

【我的答案】


### 题 2 ⭐⭐ 中级：纹理尺寸

**为什么 `texU_` 的尺寸是 `width/2 × height/2`？如果误写成 `width × height` 会怎样？**

【我的答案】


### 题 3 ⭐⭐ 中级：`-aPos.y` 的作用

**`vertex.vsh` 里 `gl_Position = vec4(aPos.x, -aPos.y, ...)` 的 `-aPos.y` 是做什么的？去掉会怎样？**

【我的答案】


### 题 4 ⭐⭐⭐ 进阶：range 不匹配

**如果你把一个 limited-range 的广播视频（Y 范围 16–235）交给这个 shader 渲染，画面会怎样？为什么？**

【我的答案】


### 题 5 ⭐⭐⭐ 进阶：为什么比 CPU 转换快

**从数据量角度估算：1920×1080 的视频，如果先在 CPU 上用 `sws_scale` 转 RGB 再显示，相比本项目直接上传 YUV 三平面，多出多少数据搬运？**

【我的答案】


---

## 8. 参考答案

<details>
<summary>题 1（为什么减 0.5）</summary>

因为 YUV 的 **Cb/Cr 以 128 为中心**（8bit 无符号），而 128/255 = **0.50196 ≈ 0.5**。

纹理用 `R8_UNorm` 读取时会自动归一化到 `[0,1]`，所以减去 0.5 就等价于"减 128"，把色度值重新变成**以 0 为中心的有符号值**。

**如果不减**：所有像素都会偏黄/偏绿（因为中心偏移了 0.5，相当于给 Cb/Cr 加了 +255 的偏置）。

</details>

<details>
<summary>题 2（纹理尺寸）</summary>

因为 4:2:0 的 U/V 平面**本来就是宽高各一半**（960×540 @ 1920×1080）。纹理尺寸必须与数据尺寸**严格一致**：

- 正确：`960×540` 纹理，采样坐标 (u,v) ∈ [0,1] 映射到 960×540 数据 → 正确
- 误写：`1920×1080` 纹理，但数据只有 960×540 → **越界读取 + 色度被拉长 2 倍**

**结果**：画面出现**横向/纵向的色彩拉伸**，以及可能的内存越界（读到了下一张纹理或未初始化内存）。

</details>

<details>
<summary>题 3（-aPos.y）</summary>

**作用**：翻转 Y 轴。

**原因**：
- OpenGL 的 NDC（标准化设备坐标）**Y 向上为大**
- 视频帧的像素**Y 向下为大**（第 0 行在顶部）

如果不翻转，画面**上下颠倒**。

**三种翻转方案**：
1. 顶点着色器 `-y`（本项目，性能最好）
2. 纹理坐标 `1.0 - TexCord.y`（等价）
3. CPU 侧 `av_image_flip`（最差，要跑 CPU 转换）

</details>

<details>
<summary>题 4（range 不匹配）</summary>

**画面会"发灰"**：对比度降低、黑不够黑、白不够白。

**原因**：limited-range 的 Y 范围是 16–235，但 shader 假设 Y 是全范围 0–255：

```glsl
yuv.x = texture2D(tex_y, TexCord).r;   // 直接用作亮度
```

- Y = 16 → shader 认为是亮度 16/255 = **0.063**（应该是 0）
- Y = 235 → shader 认为是亮度 235/255 = **0.92**（应该是 1.0）

**所以整体被"压缩"到 0.063–0.92**，黑变灰、白变浅灰，观感就是**发灰**。

**正确做法**：要么在 shader 里加 `yuv.x = (texture.r - 16/255) * 255/219`，要么在解码时用 `SWS_CS_ITU601` 的 full-range 转换。

</details>

<details>
<summary>题 5（数据量对比）</summary>

**1920×1080 的数据量**：

| 方案 | 每帧数据 | 25fps 数据量 |
|---|---|---|
| **CPU 转 RGB 后上传** | 1920×1080×3 = **6.2 MB** | 155 MB/s |
| **直接上传 YUV 三平面** | 1920×1080×1.5 = **3.1 MB** | 78 MB/s |

**节省 50% 的上传带宽**，而且**省掉了 CPU 上的 sws_scale 转换**（829 万像素 × 9 次乘加）。

**更关键的是**：`sws_scale` 是串行的 CPU 运算，在 4K 场景下可能需要 20–30 ms/帧，**直接吃掉 1 帧的延迟预算**。

**所以 shader 方案的收益是"双重的"**：既省带宽，又省时间。

</details>

---

## 9. 本节的"一句话总结"

> **YUV→RGB 的正确姿势是把三张单通道纹理交给 GPU，在 fragment shader 里用一个 3×3 矩阵完成转换；矩阵系数取决于源是 full-range 还是 limited-range，选错就会出现"发灰"——而这个判断，恰好能解释本项目截图颜色正常、以及为什么很多视频播放时发灰。**

下一篇：[`01-05-采样格式与音频.md`](01-05-采样格式与音频.md) — packed vs planar、问题 B 的完整分析