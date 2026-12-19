function result = pbao_quality_score(geometryReference,geometryReconstructed, ...
    attributeReference,attributeReconstructed,width,height, ...
    pointCloudFrameCount,attributeWeight,options)
%PBAO_QUALITY_SCORE 计算V-PCC几何视频和属性视频的感知失真。
%
%   1. 读取原始/重建YUV420视频的亮度分量；
%   2. 在三个尺度上计算带纹理权重的DSSIM；
%   3. 分别统计几何失真、属性失真以及I/P帧失真。
%
% 典型调用：
% score = pbao_quality_score(gRef,gRec,aRef,aRec,1280,1280,32,0.79, ...
%     MapsPerPointCloudFrame=2,SeparateIP=true,Verbose=false);
%
% 最常用的输出：
%   score.ip.I.geometryDistortionRaw  - 几何I帧平均失真；
%   score.ip.P.geometryDistortionRaw  - 几何P帧平均失真；
%   score.ip.I.attributeDistortionRaw - 属性I帧平均失真；
%   score.ip.P.attributeDistortionRaw - 属性P帧平均失真。

arguments
    geometryReference
    geometryReconstructed
    attributeReference
    attributeReconstructed
    width (1,1) double = 1280
    height (1,1) double = 1280
    pointCloudFrameCount (1,1) double = 32
    attributeWeight (1,1) double = 0.79
    options.MapsPerPointCloudFrame (1,1) double = 2
    options.SeparateIP (1,1) logical = true
    options.FrameTypes = strings(0,1)
    options.Verbose (1,1) logical = false
end

% 每个点云帧包含两个投影视频帧，因此32个点云帧对应64个YUV帧。
videoFrameCount = pointCloudFrameCount*options.MapsPerPointCloudFrame;
scaleWeights = [0.1,0.6,0.3];

if options.Verbose
    fprintf('计算%d个几何视频帧的感知失真...\n',videoFrameCount);
end
geometryScores = videoDistortion(geometryReference, ...
    geometryReconstructed,width,height,videoFrameCount,scaleWeights);

if options.Verbose
    fprintf('计算%d个属性视频帧的感知失真...\n',videoFrameCount);
end
attributeScores = videoDistortion(attributeReference, ...
    attributeReconstructed,width,height,videoFrameCount,scaleWeights);

% 整体结果是所有投影视频帧的平均值；数值越小表示失真越小。
result.overall = scoreSummary(geometryScores,attributeScores,attributeWeight);
result.distortionScore = result.overall.distortionScore;

% 当前V-PCC配置的投影帧顺序为I、P、I、P……。
% 如果调用者提供FrameTypes，则直接使用给定的帧类型序列。
if options.SeparateIP
    if isempty(options.FrameTypes)
        frameTypes = repmat(["I";"P"],pointCloudFrameCount,1);
    else
        frameTypes = upper(string(options.FrameTypes(:)));
    end
    result.ip.I = scoreSummary(geometryScores(frameTypes=="I"), ...
        attributeScores(frameTypes=="I"),attributeWeight);
    result.ip.P = scoreSummary(geometryScores(frameTypes=="P"), ...
        attributeScores(frameTypes=="P"),attributeWeight);
end

if options.Verbose
    fprintf('几何平均失真：%.12g\n',result.overall.geometryDistortionRaw);
    fprintf('属性平均失真：%.12g\n',result.overall.attributeDistortionRaw);
end
end

function scores = videoDistortion(referencePath,reconstructedPath, ...
    width,height,frameCount,scaleWeights)
%VIDEODISTORTION 逐帧读取一对YUV420视频并计算多尺度感知失真。
referenceFile = fopen(referencePath,'rb');
reconstructedFile = fopen(reconstructedPath,'rb');
referenceCleanup = onCleanup(@() fclose(referenceFile));
reconstructedCleanup = onCleanup(@() fclose(reconstructedFile));

scores = zeros(frameCount,1);
for frame = 1:frameCount
    referenceImage = readLuma(referenceFile,width,height);
    reconstructedImage = readLuma(reconstructedFile,width,height);
    scores(frame) = multiscaleDistortion(referenceImage, ...
        reconstructedImage,scaleWeights);
end
end

function image = readLuma(fileId,width,height)
%READLUMA 读取一帧8-bit YUV420的Y分量，并跳过该帧的U、V分量。
pixelCount = width*height;
pixels = fread(fileId,pixelCount,'*uint8');
image = double(reshape(pixels,[width,height])');
fseek(fileId,pixelCount/2,'cof');
end

function score = multiscaleDistortion(referenceImage,reconstructedImage, ...
    scaleWeights)
%MULTISCALEDISTORTION 计算三个尺度的失真并进行乘性融合。
%
% 第1/2/3尺度的图像尺寸依次为原图、1/2和1/4；对应CTU尺寸分别
% 为64、32和16。每个尺度先累加所有CTU失真，再按照[0.1,0.6,0.3]
% 做加权几何平均，得到当前视频帧的最终PPCM失真。
scaleDistortion = zeros(1,3);
reference = referenceImage;
reconstructed = reconstructedImage;

for scale = 1:3
    scaleDistortion(scale) = sum(weightedDssim(reference, ...
        reconstructed,2^(scale-1)),'all');
    if scale < 3
        reference = imresize(reference,0.5,'bilinear');
        reconstructed = imresize(reconstructed,0.5,'bilinear');
    end
end
score = prod(scaleDistortion.^scaleWeights);
end

function distortion = weightedDssim(reference,reconstructed,scaleFactor)
%WEIGHTEDDSSIM 计算一个尺度上每个CTU的纹理加权DSSIM。
ctuSize = 64/scaleFactor;
radius = 5;
[x,y] = meshgrid(-radius:radius,-radius:radius);
window = exp(-(x.^2+y.^2)/(2*1.5^2));
window = window/sum(window,'all');

C1 = (0.01*255)^2;
C2 = (0.03*255)^2;
mu1 = filter2(window,reference,'same');
mu2 = filter2(window,reconstructed,'same');
mu1Square = mu1.^2;
mu2Square = mu2.^2;
mu12 = mu1.*mu2;
sigma1 = filter2(window,reference.^2,'same')-mu1Square;
sigma2 = filter2(window,reconstructed.^2,'same')-mu2Square;
sigma12 = filter2(window,reference.*reconstructed,'same')-mu12;
ssimPixels = ((2*mu12+C1)./(mu1Square+mu2Square+C1)).* ...
    ((2*sigma12+C2)./(sigma1+sigma2+C2));
ctuSsim = blockMean(ssimPixels,ctuSize);

xKernel = [-3,0,3;-10,0,10;-3,0,3];
yKernel = [-3,-10,-3;0,0,0;3,10,3];
xGradient = conv2(reference,xKernel,'valid')/16;
yGradient = conv2(reference,yKernel,'valid')/16;
texture = blockMean(sqrt(xGradient.^2+yGradient.^2),ctuSize);

textureMean = mean(texture,1);
textureStd = std(texture,0,1);
constantColumn = textureStd<=eps(max(abs(texture),[],1));
textureStd(constantColumn) = 1;
texture = (texture-textureMean)./textureStd;
texture(:,constantColumn) = 0;
texture = max(0.01,texture/6+0.5);

distortion = (1-ctuSsim).*texture;
end

function means = blockMean(matrix,blockSize)
%BLOCKMEAN 将图像划分为CTU块，并返回每个块的平均值。
[rows,columns] = size(matrix);
blockRows = ceil(rows/blockSize);
blockColumns = ceil(columns/blockSize);
means = zeros(blockRows,blockColumns);
for blockRow = 1:blockRows
    rowRange = (blockRow-1)*blockSize+1:min(blockRow*blockSize,rows);
    for blockColumn = 1:blockColumns
        columnRange = (blockColumn-1)*blockSize+1: ...
            min(blockColumn*blockSize,columns);
        means(blockRow,blockColumn) = mean( ...
            matrix(rowRange,columnRange),'all');
    end
end
end

function summary = scoreSummary(geometryScores,attributeScores,attributeWeight)
%SCORESUMMARY 汇总指定帧集合的几何、属性及加权融合失真。
geometryMean = mean(geometryScores,'all');
attributeMean = mean(attributeScores,'all');
summary = struct( ...
    'geometryDistortionRaw',geometryMean, ...
    'attributeDistortionRaw',attributeMean, ...
    'distortionScore',(1-attributeWeight)*geometryMean+ ...
    attributeWeight*attributeMean);
end
