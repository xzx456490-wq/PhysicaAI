#!/usr/bin/env python3
"""Refresh measured summary tables from completed local test results."""
import json,pathlib,re
root=pathlib.Path(__file__).resolve().parents[1]
records=root/'records'
report=root/'docs/测试与验收报告.md'
text=report.read_text(encoding='utf-8')
for title,name in [('物理 / 工具 / 存档','core'),('本地真实HTTP协议闭环','api'),('原生桌面与聊天交互','desktop'),('Metal画质和帧率','visual')]:
 data=json.loads((records/(name+'-test-results.json')).read_text())
 row=f'| {title} | {len(data["results"])} | {data["failures"]} | [JSON](../records/{name}-test-results.json) |'
 text=re.sub(r'^\| '+re.escape(title)+r' \|.*$',lambda _:row,text,flags=re.M)
visual=json.loads((records/'visual-test-results.json').read_text())
for row in visual['results']:
 if 'mean_fps' not in row:continue
 config=f'内部3D比例 {row["scale_3d"]}，MSAA {"4×" if row["msaa"]==2 else "2×"}，散射{row["atmosphere_samples"]}步' if 'scale_3d' in row else '超高画质 + 5天体 + 轨迹，完整运行'
 replacement=f'| {row["test"]} | {row["mean_fps"]:.2f} | {row["p95_ms"]:.3f} | {config} |'
 text=re.sub(r'^\| '+re.escape(row['test'])+r' \|.*$',lambda _:replacement,text,flags=re.M)
if 'frame_post_draw' not in text:
 text=text.replace('基准为1440×900窗口，','采用RenderingServer.frame_post_draw统计真正完成绘制的帧，而非逻辑更新回调。最终纹理均启用mipmap和高质量BPTC/ASTC GPU压缩。基准为1440×900窗口，')
core=json.loads((records/'core-test-results.json').read_text())
friction=next((x for x in core['results'] if '摩擦参数' in x['test']),None)
if friction and '摩擦对照实测' not in text:
 text=text.replace('## M5 实测画质和帧率', '摩擦对照实测：同为3m/s初速度的两个真实立方体，在同一地面分别设置μ=0和μ=0.8，1秒后横向速度为'+json.dumps(friction['measured'],ensure_ascii=False)+'；未使用手动衰减速度替代接触求解。\n\n## M5 实测画质和帧率')
report.write_text(text,encoding='utf-8')
print('Updated report from final JSON results.')
