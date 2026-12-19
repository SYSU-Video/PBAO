# PBAO

**Perceptually Optimized Bit Allocation Between Attribute and Geometry for Video-Based Point Cloud Compression** [[Paper]](https://doi.org/10.1109/TCSVT.2026.3716417)

Yun Zhang, Lewen Fan, Mao Cui, Xiaoxia Huang, and Sam Kwong  
*IEEE Transactions on Circuits and Systems for Video Technology (TCSVT)*, 2026

## Abstract

Video-Based Point Cloud Compression (V-PCC) decomposes a dynamic point cloud into attribute, geometry and occupancy videos and then compresses them with video encoders separately. However, the visual importance of attribute and geometry videos are not equal and vary with the point clouds. In this paper, we propose a perceptually optimized bit allocation between attribute and geometry for V-PCC to exploit visual redundancies.

Firstly, we propose a Point Cloud Quality Assessment based on Adaptive Visual Importance of Geometry and Attribute (PCQA-AVIGA) to accurately measure the perceptual quality of distorted point clouds, where the visual importance of geometry and attribute distortions is adaptively assigned. Secondly, we derive 2D and 3D perceptual distortion models and rate models to accurately model the relationships between PCQA-AVIGA, bit rate and the quantization steps of attribute and geometry videos. Finally, based on the PCQA-AVIGA, the predicted visual importance and the rate-distortion models, we propose a Perceptual Bit Allocation Optimization (PBAO) for V-PCC, where bits between the geometry and attribute videos are properly assigned to maximize the overall perceptual quality of point clouds with bit rate constraint. In addition, by considering the Intra- and Inter-frame characteristics in V-PCC, two PBAO models are developed to improve the coding performance.

Experimental results show that the proposed PBAO reduces an average of 6.44% BDBR as compared with the latest V-PCC. Moreover, the perceptual quality is further improved.

![PBAO uses predicted visual importance weights to allocate bits between attribute and geometry video encoders.](framework.png)

*Fig. 3. Framework of the proposed PBAO for V-PCC.*

# PBAO 编码与参数预测流程

当前示例以 `loot` 序列的前 32 帧为对象，先用 V-PCC 的 5 个原始码率点建立码率—失真模型，再预测 S-PBAO 和 D-PBAO 的量化参数，最后使用预测参数重新编码。

完整流程为：

```text
原始 PLY 预测属性/几何视觉权重
        ↓
V-PCC 五点预编码
        ↓
提取几何/属性码率 + 计算 I/P 感知失真
        ↓
生成 RData.mat 和 DData.mat
        ↓
PBAO_Prediction 拟合模型并预测 QP
        ↓
写入 S-PBAO / D-PBAO 配置并重新编码
```

## 1. 运行环境

- Windows 10/11；批处理脚本需要在本目录下运行。
- MATLAB，建议 R2021b 或更高版本。
- MATLAB Image Processing Toolbox：用于 `ssim`、`imresize`、`imfilter` 等感知失真计算。
- MATLAB Curve Fitting Toolbox：用于 PBAO 码率模型的非线性拟合。
- MATLAB Computer Vision Toolbox：用于读取 PLY 点云。
- MATLAB Statistics and Machine Learning Toolbox：用于点云 K 近邻搜索。
- `PccAppEncoder.exe` 及其调用的 HM 编码器应能正常运行。
- 原始点云文件应放在 `ply` 目录，实际相对路径由 `cfg\sequence\loot_vox10.cfg` 中的 `uncompressedDataPath` 决定。

当前 `loot_vox10.cfg` 的起始帧为 1000、编码帧数为 32，因此需要能够读取：

```text
ply\soldier\loot_vox10_1000.ply
...
ply\soldier\loot_vox10_1031.ply
```

如果点云位于其他目录，请修改序列配置中的 `uncompressedDataPath`，或修改批处理中的 `--uncompressedDataFolder`。

## 2. 关键文件

```text
PIPELINE
├─ encode_vpcc_5rates.bat       V-PCC 五个原始码率点预编码
├─ encode_spbao_5rates.bat      S-PBAO 五点编码
├─ encode_dpbao_5rates.bat      D-PBAO 五点编码
├─ PccAppEncoder.exe
├─ cfg
│  ├─ common                    V-PCC 公共配置
│  ├─ condition                 编码条件配置
│  ├─ sequence                  点云序列配置
│  ├─ rate                      原始及预测的几何/属性 QP
│  └─ hm                        D-PBAO 的 I/P 视频编码配置
├─ data\VPCC                    V-PCC 日志、中间 YUV 和 MAT 数据
└─ matlab
   ├─ extract_encoded_data.mlx  从日志/YUV 生成 RData 和 DData
   ├─ pbao_quality_score.m      几何/属性 I/P 感知失真计算
   ├─ PBAO_Weight_Prediction.m  从原始 PLY 预测属性/几何视觉权重
   ├─ PBAO_Prediction.m         S-PBAO、D-PBAO 参数预测
   ├─ qp_prediction.mlx         参数预测调用示例
   └─ soldier_merge_Ddata.mat   论文方法使用的失真归一化基准
```

## 3. 第一步：预测内容权重

以 `loot` 的第一帧原始点云预测属性权重 `wi`：

```matlab
cd('D:\Desktop\PBAO代码\PIPELINE\matlab');
plyFile = 'D:\Desktop\PBAO代码\PIPELINE\data\loot_vox10_1000.ply';
[wi, geometryWeight, weightFeatures] = PBAO_Weight_Prediction(plyFile);
```

`wi` 是论文中的属性视觉重要性权重，可直接传入 `PBAO_Prediction`；
`geometryWeight` 等于 `1-wi`。默认使用论文引用的 3D-NSS 官方实现中的
10 个近邻。若需要严格按论文正文给出的 `k=3` 计算：

```matlab
[wi, geometryWeight, weightFeatures] = PBAO_Weight_Prediction(plyFile, 3);
```

使用当前 `loot_vox10_1000.ply` 实测：默认官方实现口径得到
`wi = 0.807280`，正文 `k=3` 口径得到 `wi = 0.630073`。论文表格中的
`0.79` 与正文给出的 `k=3` 不能直接互相复现，因此代码不硬编码论文表值；
核对实验时应明确采用哪一种近邻口径以及是否对多帧特征取平均。

## 4. 第二步：V-PCC 五点预编码

在 Windows 命令提示符中执行：

```bat
cd /d D:\Desktop\PBAO代码\PIPELINE
encode_vpcc_5rates.bat
```

脚本依次加载 `cfg\rate\ctc-r1.cfg` 至 `ctc-r5.cfg`，编码 `loot` 的 32 帧点云，并保留几何、属性和占用图等中间 YUV 文件。

运行前必须先创建脚本使用的输出目录，否则 Windows 的日志重定向会失败：

```bat
mkdir data\VPCC\loot
```


## 5. 第三步：生成五个 RD 数据点

在 MATLAB 中执行：

```matlab
cd('D:\Desktop\PBAO代码\PIPELINE\matlab');
run('extract_encoded_data.mlx');
```

该 Live Script 完成两个独立任务：

1. 从 r1–r5 编码日志中提取几何、属性、I/P 帧码率和原始 QP；
2. 调用 `pbao_quality_score.m`，从原始/重建几何和属性 YUV 中计算 I/P 感知失真。

```text
data\VPCC\loot_vpcc32_RData.mat
data\VPCC\loot_vpcc32_DData.mat
```

## 6. 第四步：预测 S-PBAO 和 D-PBAO 参数

在 MATLAB 中执行：
```matlab
rateFile = 'D:\Desktop\PBAO代码\PIPELINE\data\VPCC\loot_vpcc32_RData.mat';
ppcmFile = 'D:\Desktop\PBAO代码\PIPELINE\data\VPCC\loot_vpcc32_DData.mat';
[spbaoPrediction, dpbaoPrediction] = PBAO_Prediction(rateFile, ppcmFile, wi);
```

输出格式为：

- `spbaoPrediction`：`RatePoint, GeometryQP, AttributeQP`；
- `dpbaoPrediction`：`RatePoint, IGeometryQP, IAttributeQP, PGeometryQP, PAttributeQP`。


## 7. 第五步：填写预测配置

S-PBAO 的预测结果填写到：

```text
cfg\rate\loot\c-r1.cfg
...
cfg\rate\loot\c-r5.cfg
```

其中 `GeometryQP` 对应 `geometryQP`，`AttributeQP` 对应 `attributeQP`。

D-PBAO 的 I 帧预测结果填写到：

```text
cfg\rate\loot\Ic-r1.cfg
...
cfg\rate\loot\Ic-r5.cfg
```

D-PBAO 的 P 帧参数通过下列 HM 配置控制：

```text
cfg\hm\ctc-hm-geometry-ai-loot-r1.cfg
cfg\hm\ctc-hm-attribute-ai-loot-r1.cfg
...
cfg\hm\ctc-hm-geometry-ai-loot-r5.cfg
cfg\hm\ctc-hm-attribute-ai-loot-r5.cfg
```

修改 HM 配置时需要根据预测的 I/P QP 设置基准 QP 和 P 帧偏移，不能仅修改 `Ic-r*.cfg`。

## 8. 第六步：执行 PBAO 编码

S-PBAO：

```bat
cd /d D:\Desktop\PBAO代码\PIPELINE
encode_spbao_5rates.bat
```

D-PBAO：

```bat
cd /d D:\Desktop\PBAO代码\PIPELINE
encode_dpbao_5rates.bat
```


