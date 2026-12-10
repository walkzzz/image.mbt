/// # JPEG 色度上采样（libjpeg fancy upsampling 移植）
///
/// 4:2:0 / 4:2:2 的色度分辨率是亮度的一半，解码时要放大回亮度网格。以前用最近邻
/// （一个色度值铺满 2×2 像素），放大处会出现方块状边缘；libjpeg 默认用"三角滤波"
/// （`h2v2_fancy_upsample` / `h2v1_fancy_upsample`）——按 3/4·近邻 + 1/4·远邻 加权，
/// 相当于权重 9/16、3/16、3/16、1/16 的双线性，边缘平滑很多。
///
/// 本文件按 libjpeg `jdsample.c` 的公式逐位复刻，只依赖整数运算：
/// - `h2v1`：水平 2:1，偶数列 `(3·this + last + 2) >> 2`、奇数列 `(3·this + next + 1) >> 2`；
/// - `h2v2`：水平 + 垂直各 2:1，先算列和 `colsum = 3·近行 + 远行`，
///   偶数列 `(3·colsum + lastsum + 8) >> 4`、奇数列 `(3·colsum + nextsum + 7) >> 4`。
///
/// 边界（首/末行、首/末列）用复制钳制，与 libjpeg 在输入数组两侧填 context 行的效果一致。

///|
/// 把 `v` 钳到 `[lo, hi]`
fn jpeg_clamp_i32(v : Int32, lo : Int32, hi : Int32) -> Int32 {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// 一列上的"行加权和"：`3·近行 + 远行`（libjpeg 的 `colsum`）
fn jpeg_colsum(
  plane : Array[Int32],
  stride : Int32,
  near_row : Int32,
  far_row : Int32,
  c : Int32,
) -> Int32 {
  plane[near_row * stride + c] * 3 + plane[far_row * stride + c]
}

///|
/// 水平 2:1 三角滤波上采样（libjpeg `h2v1_fancy_upsample`）
///
/// `stride` 是原平面的行跨距（可能大于有效宽 `dw`，块对齐留下的余量）。
/// 返回 `(放大后的平面, 宽, 高)`；宽 = `dw * 2`，高不变。
fn jpeg_fancy_h2v1(
  plane : Array[Int32],
  stride : Int32,
  dw : Int32,
  dh : Int32,
) -> (Array[Int32], Int32, Int32) {
  let uw = dw * 2
  let out : Array[Int32] = Array::make(uw * dh, 0)
  for y in 0..<dh {
    for x in 0..<uw {
      let cx = x >> 1
      let near = plane[y * stride + cx]
      let neighbor = if (x & 1) == 0 {
        plane[y * stride + jpeg_clamp_i32(cx - 1, 0, dw - 1)]
      } else {
        plane[y * stride + jpeg_clamp_i32(cx + 1, 0, dw - 1)]
      }
      out[y * uw + x] = if (x & 1) == 0 {
        (near * 3 + neighbor + 2) >> 2
      } else {
        (near * 3 + neighbor + 1) >> 2
      }
    }
  }
  (out, uw, dh)
}

///|
/// 水平 + 垂直各 2:1 三角滤波上采样（libjpeg `h2v2_fancy_upsample`）
///
/// 返回 `(放大后的平面, 宽, 高)`；宽高各 ×2。权重合计 9/16、3/16、3/16、1/16（见 libjpeg 注释）。
fn jpeg_fancy_h2v2(
  plane : Array[Int32],
  stride : Int32,
  dw : Int32,
  dh : Int32,
) -> (Array[Int32], Int32, Int32) {
  let uw = dw * 2
  let uh = dh * 2
  let out : Array[Int32] = Array::make(uw * uh, 0)
  for y in 0..<uh {
    let cy = y >> 1
    // 偶数行离上一行近，奇数行离下一行近（越界复制边缘行）
    let far = if (y & 1) == 0 {
      jpeg_clamp_i32(cy - 1, 0, dh - 1)
    } else {
      jpeg_clamp_i32(cy + 1, 0, dh - 1)
    }
    for x in 0..<uw {
      let cx = x >> 1
      let this_sum = jpeg_colsum(plane, stride, cy, far, cx)
      let neighbor_sum = if (x & 1) == 0 {
        jpeg_colsum(plane, stride, cy, far, jpeg_clamp_i32(cx - 1, 0, dw - 1))
      } else {
        jpeg_colsum(plane, stride, cy, far, jpeg_clamp_i32(cx + 1, 0, dw - 1))
      }
      out[y * uw + x] = if (x & 1) == 0 {
        (this_sum * 3 + neighbor_sum + 8) >> 4
      } else {
        (this_sum * 3 + neighbor_sum + 7) >> 4
      }
    }
  }
  (out, uw, uh)
}

///|
/// 按采样因子选择上采样方式：2×2 → `h2v2` 三角滤波，2×1 → `h2v1` 三角滤波，
/// 其他（整分辨或罕见比例）保持原平面并按最近邻取样。
///
/// 第四项 `true` 表示返回平面已在亮度网格上，取样直接用 `(ox, oy)`。
fn jpeg_upsample_plane(
  plane : Array[Int32],
  stride : Int32,
  dw : Int32,
  dh : Int32,
  scale_h : Int32,
  scale_v : Int32,
) -> (Array[Int32], Int32, Int32, Bool) {
  if scale_h == 2 && scale_v == 2 {
    let (up, uw, uh) = jpeg_fancy_h2v2(plane, stride, dw, dh)
    (up, uw, uh, true)
  } else if scale_h == 2 && scale_v == 1 {
    let (up, uw, uh) = jpeg_fancy_h2v1(plane, stride, dw, dh)
    (up, uw, uh, true)
  } else {
    // 保持原平面：返回的"宽"必须是真实行跨距（块对齐留下 padding 列），
    // 取样按 neighest 索引 stride，边界钳制交给调用方按有效宽处理
    (plane, stride, dh, false)
  }
}

///|
/// 从（可能已上采样的）分量平面取样一个像素
fn jpeg_plane_pixel(
  planes : Array[Array[Int32]],
  plane_w : Array[Int32],
  plane_h : Array[Int32],
  on_luma_grid : Array[Bool],
  ci : Int32,
  ox : Int32,
  oy : Int32,
  hi : Int32,
  vi : Int32,
  max_h : Int32,
  max_v : Int32,
) -> Int32 {
  let pw = plane_w[ci]
  let ph = plane_h[ci]
  if on_luma_grid[ci] {
    planes[ci][jpeg_clamp_i32(oy, 0, ph - 1) * pw +
    jpeg_clamp_i32(ox, 0, pw - 1)]
  } else {
    let sx = jpeg_clamp_i32(ox * hi / max_h, 0, pw - 1)
    let sy = jpeg_clamp_i32(oy * vi / max_v, 0, ph - 1)
    planes[ci][sy * pw + sx]
  }
}

///|
/// CMYK / YCCK → RGB（Adobe 惯例）。
///
/// Adobe 产出的四分量 JPEG 样本是**倒置**的油墨量：0 表示满墨、255 表示无墨，
/// 因此合成公式是 `r = C·K/255` 而不是 `r = (1-C)(1-K)`。
/// `transform == 2`（YCCK）时前三个分量先按 YCbCr 解成"倒置 CMY"，故需取补。
/// 与 libjpeg 的 `ycck_cmyk_convert` + Adobe `k*c/255` 口径一致。
fn jpeg_cmyk_to_rgb(
  c0 : Int32,
  m0 : Int32,
  y0 : Int32,
  k : Int32,
  transform : Int32,
) -> (Int32, Int32, Int32) {
  let mut c = c0
  let mut m = m0
  let mut y = y0
  if transform == 2 {
    let (r0, g0, b0) = ycbcr_to_rgb(c0, m0, y0)
    c = 255 - r0
    m = 255 - g0
    y = 255 - b0
  }
  let kk = jpeg_clamp_i32(k, 0, 255)
  let (r, g, b) = (
    (jpeg_clamp_i32(c, 0, 255) * kk + 127) / 255,
    (jpeg_clamp_i32(m, 0, 255) * kk + 127) / 255,
    (jpeg_clamp_i32(y, 0, 255) * kk + 127) / 255,
  )
  (r, g, b)
}

///|
/// 倒置域 ↔ 实色域的一次映射：`v_inv` 是 Adobe 倒置的油墨量（0 = 满墨）。
///
/// `/Decode` 定义在**实色**样本上，所以先把 `v_inv` 翻成实色、映射、再翻回倒置域，
/// 交给 `jpeg_cmyk_to_rgb` 的合成公式（`c·k/255`）。
fn jpeg_map_inverted(v_inv : Int32, lo : Double, hi : Double) -> Int32 {
  let real = 255 - jpeg_clamp_i32(v_inv, 0, 255)
  255 - jpeg_decode_sample(real, lo, hi)
}

///|
/// 样本域线性映射：把样本值 `v`（0–255）按 `[lo, hi]` 映射回 0–255。
///
/// 语义与 PDF 图像字典的 `/Decode` 完全一致（`[1 0]` 反相、`[0 1]` 原样、
/// `[0 0.5]` 白点压缩），只是刻意<b>不</b>和 pdf 包耦合：JPEG 解码器只认「每通道一对区间」。
/// `span == 0` 表示退化区间，按规范取该区间的左端点（这里退化成恒等，由调用方保证不传）。
fn jpeg_decode_sample(v : Int32, lo : Double, hi : Double) -> Int32 {
  let span = hi - lo
  let mut o = (v.to_double() / 255.0 - lo) / span * 255.0
  if o < 0.0 {
    o = 0.0
  }
  if o > 255.0 {
    o = 255.0
  }
  (o + 0.5).to_int()
}

///|
/// `/Decode` 数组是否恒等（全 `[0 1]`）：恒等时调用方直接跳过多余一圈映射，
/// 保证「没有 /Decode」与「/Decode [0 1 …]」两条路径逐字节一致。
fn jpeg_decode_is_identity(map : Array[Double]) -> Bool {
  let n = map.length() / 2
  for i in 0..<n {
    if map[i * 2] != 0.0 || map[i * 2 + 1] != 1.0 {
      return false
    }
  }
  true
}

///|
/// 分量平面 → RGB（灰度复制三通道）。色度走三角滤波上采样，其余按采样因子最近邻取样。
///
/// 这是 baseline（`jpeg_decode_scan`）与 progressive（`jpeg_progressive_output`）共用的收尾步骤：
/// 两者解码阶段都产出"每分量按块网格铺好的整幅平面"，差别只在系数怎么攒。
///
/// `sample_map` 是样本域映射（PDF `/Decode` 语义，`2*nc` 个值、每通道一对），
/// **必须作用在样本域、且早于 CMYK 合成**：四分量时反相 CMYK 再合成与合成后反相 RGB
/// 不是一回事（K 会把两者拉开），所以映射点放在读取原始样本之后、`jpeg_cmyk_to_rgb` 之前。
/// 长度与分量数不匹配时按「无映射」处理（宁可原样，不要半套映射）。
fn jpeg_planes_to_rgb(
  header : JpegHeader,
  planes : Array[Array[Int32]],
  plane_w : Array[Int32],
  max_h : Int32,
  max_v : Int32,
  sample_map~ : Array[Double]? = None,
) -> @types.Image {
  let map = match sample_map {
    Some(mp) =>
      if mp.length() >= 2 * header.num_components {
        Some(mp)
      } else {
        None
      }
    None => None
  }
  let width = header.width
  let height = header.height
  let nc = header.num_components
  let out : Array[Byte] = Array::make(width * height * 3, b'\x00')
  // 每分量：上采样后的平面 + 宽高 + 是否已落在亮度网格
  let s_planes : Array[Array[Int32]] = []
  let s_w : Array[Int32] = Array::make(4, 0)
  let s_h : Array[Int32] = Array::make(4, 0)
  let on_grid : Array[Bool] = Array::make(4, false)
  for ci in 0..<nc {
    let hi = header.component_h[ci]
    let vi = header.component_v[ci]
    let dw = (width * hi + max_h - 1) / max_h
    let dh = (height * vi + max_v - 1) / max_v
    let (p, pw, ph, up) = jpeg_upsample_plane(
      planes[ci],
      plane_w[ci],
      dw,
      dh,
      max_h / hi,
      max_v / vi,
    )
    s_planes.push(p)
    s_w[ci] = pw
    s_h[ci] = ph
    on_grid[ci] = up
  }
  let h0 = header.component_h[0]
  let v0 = header.component_v[0]
  for oy in 0..<height {
    for ox in 0..<width {
      let oidx = (oy * width + ox) * 3
      if nc == 1 {
        let v = jpeg_plane_pixel(
          s_planes, s_w, s_h, on_grid, 0, ox, oy, h0, v0, max_h, max_v,
        )
        let vb = match map {
          Some(mp) =>
            jpeg_decode_sample(jpeg_clamp_i32(v, 0, 255), mp[0], mp[1]).to_byte()
          None => v.to_byte()
        }
        out[oidx] = vb
        out[oidx + 1] = vb
        out[oidx + 2] = vb
      } else if nc == 4 {
        // CMYK / YCCK（Adobe 惯例）：样本存的是「倒置」油墨量，0 = 满墨、255 = 无墨。
        // transform=2（YCCK）先按 YCbCr 解出倒置 CMY，再取补回倒置空间。
        let c = jpeg_plane_pixel(
          s_planes,
          s_w,
          s_h,
          on_grid,
          0,
          ox,
          oy,
          header.component_h[0],
          header.component_v[0],
          max_h,
          max_v,
        )
        let m = jpeg_plane_pixel(
          s_planes,
          s_w,
          s_h,
          on_grid,
          1,
          ox,
          oy,
          header.component_h[1],
          header.component_v[1],
          max_h,
          max_v,
        )
        let yv = jpeg_plane_pixel(
          s_planes,
          s_w,
          s_h,
          on_grid,
          2,
          ox,
          oy,
          header.component_h[2],
          header.component_v[2],
          max_h,
          max_v,
        )
        let k = jpeg_plane_pixel(
          s_planes,
          s_w,
          s_h,
          on_grid,
          3,
          ox,
          oy,
          header.component_h[3],
          header.component_v[3],
          max_h,
          max_v,
        )
        let (r, g, b) = match map {
          Some(mp) => {
            // 映射作用在「实色（非倒置）CMYK」上：先把 YCCK 解成倒置 CMY，
            // 再倒到实色域映射，最后倒回倒置域交给合成（transform 传 -1 防止二次转换）。
            let (c0, m0, y0) = if header.adobe_transform == 2 {
              let (r0, g0, b0) = ycbcr_to_rgb(c, m, yv)
              (
                255 - jpeg_clamp_i32(r0, 0, 255),
                255 - jpeg_clamp_i32(g0, 0, 255),
                255 - jpeg_clamp_i32(b0, 0, 255),
              )
            } else {
              (c, m, yv)
            }
            let c1 = jpeg_map_inverted(c0, mp[0], mp[1])
            let m1 = jpeg_map_inverted(m0, mp[2], mp[3])
            let y1 = jpeg_map_inverted(y0, mp[4], mp[5])
            let k1 = jpeg_map_inverted(k, mp[6], mp[7])
            jpeg_cmyk_to_rgb(c1, m1, y1, k1, -1)
          }
          None => jpeg_cmyk_to_rgb(c, m, yv, k, header.adobe_transform)
        }
        out[oidx] = r.to_byte()
        out[oidx + 1] = g.to_byte()
        out[oidx + 2] = b.to_byte()
      } else {
        let yv = jpeg_plane_pixel(
          s_planes, s_w, s_h, on_grid, 0, ox, oy, h0, v0, max_h, max_v,
        )
        let cb = jpeg_plane_pixel(
          s_planes,
          s_w,
          s_h,
          on_grid,
          1,
          ox,
          oy,
          header.component_h[1],
          header.component_v[1],
          max_h,
          max_v,
        )
        let cr = jpeg_plane_pixel(
          s_planes,
          s_w,
          s_h,
          on_grid,
          2,
          ox,
          oy,
          header.component_h[2],
          header.component_v[2],
          max_h,
          max_v,
        )
        // 三分量：PDF 的 `/Decode` 定义在**输出色空间（RGB）**的样本上，不是 JPEG 内部的
        // YCbCr，所以映射只能放在 YCbCr→RGB 之后。顺序搞反会得到「反相后的青色发绿」这类错色。
        let (r0, g0, b0) = ycbcr_to_rgb(yv, cb, cr)
        let (r, g, b) = match map {
          Some(mp) =>
            (
              jpeg_decode_sample(jpeg_clamp_i32(r0, 0, 255), mp[0], mp[1]),
              jpeg_decode_sample(jpeg_clamp_i32(g0, 0, 255), mp[2], mp[3]),
              jpeg_decode_sample(jpeg_clamp_i32(b0, 0, 255), mp[4], mp[5]),
            )
          None => (r0, g0, b0)
        }
        out[oidx] = r.to_byte()
        out[oidx + 1] = g.to_byte()
        out[oidx + 2] = b.to_byte()
      }
    }
  }
  @types.Image::{ width, height, channels: 3, data: Bytes::from_array(out), }
}
