function [spbaoPrediction,dpbaoPrediction] = ...
    PBAO_Prediction(rateFile,ppcmFile,wi)
%PBAO_PREDICTION 根据五个原始V-PCC码率点预测S-PBAO和D-PBAO的QP。
%
% 输入：
%   rateFile - 编码日志整理得到的码率MAT文件；
%   ppcmFile - 感知失真计算得到的失真MAT文件；
%   wi       - 属性失真权重。
%
% 输出：
%   spbaoPrediction - S-PBAO的五组[几何QP, 属性QP]；
%   dpbaoPrediction - D-PBAO的五组[I几何QP, I属性QP, P几何QP, P属性QP]。

% 第一步：读取五点码率和失真
data = prepareData(rateFile,ppcmFile,wi);

% 第二步：分别建立单模型、I帧模型和P帧模型。
% 模型形式为：
% R = r1*qG^r2 + r3*qA^r4 + r5
% D = d1*qG + d2*qA + d3
modelS = fitPbaoModel(data.qG,data.qA,data.RG,data.RA, ...
    data.DGS,data.DAS);
modelI = fitPbaoModel(data.qG,data.qA,data.RGI,data.RAI, ...
    data.DGI,data.DAI);
modelP = fitPbaoModel(data.qG,data.qAP,data.RGP,data.RAP, ...
    data.DGP,data.DAP);

% 第三步：S-PBAO直接针对五个总目标码率预测一组几何/属性QP。
[spG,spA] = predictQp(modelS,data.RTotal,"S",[],[]);
spbaoPrediction = table((1:5)',spG,spA, ...
    'VariableNames',{'RatePoint','GeometryQP','AttributeQP'});

% 第四步：D-PBAO先预测I帧QP，再以I帧量化步长为P帧下界预测P帧QP。
[iG,iA,iGstep,iAstep] = predictQp( ...
    modelI,data.RTotalI,"I",[],[]);
[pG,pA] = predictQp(modelP,data.RTotalP,"P",iGstep,iAstep);
dpbaoPrediction = table((1:5)',iG,iA,pG,pA, ...
    'VariableNames',{'RatePoint','IGeometryQP','IAttributeQP', ...
    'PGeometryQP','PAttributeQP'});

% 显示最终预测QP
disp('S-PBAO预测QP：');
disp(spbaoPrediction);
disp('D-PBAO预测QP：');
disp(dpbaoPrediction);
end

function data = prepareData(rateFile,ppcmFile,wi)
%PREPAREDATA 读取码率/PPCM数据，完成QP到Qstep转换和感知失真归一化。
rate = load(rateFile);
ppcm = load(ppcmFile);
normalizationFile = fullfile(fileparts(mfilename('fullpath')), ...
    'soldier_merge_Ddata.mat');
normal = load(normalizationFile,'GPPCMII','GPPCMPP','APPCMI','APPCMP');

[qpList,qstepList] = qpTable();
data.qG = qpToStep(rate.gQP,qpList,qstepList);
data.qA = qpToStep(rate.tQP,qpList,qstepList);
data.qAP = qpToStep(rate.tQP+3,qpList,qstepList);

data.RG = rate.RG_rate(:);
data.RA = rate.RA_rate(:);
data.RGI = rate.RGI(:);
data.RAI = rate.RAI(:);
data.RGP = rate.RGP(:);
data.RAP = rate.RAP(:);
data.RTotal = rate.Rtotal_rate(:);
data.RTotalI = rate.RTotalI(:);
data.RTotalP = rate.RTotalP(:);

GdisI = ppcm.GPPCMI(:)/max(normal.GPPCMII);
GdisP = ppcm.GPPCMP(:)/max(normal.GPPCMPP);
AdisI = ppcm.PPCMI(:)/max(normal.APPCMI);
AdisP = ppcm.PPCMP(:)/max(normal.APPCMP);

% S模型使用I、P失真之和；I/P模型分别使用对应帧类型的失真。
data.DGS = (1-wi)*(GdisI+GdisP);
data.DAS = wi*(AdisI+AdisP);
data.DGI = (1-wi)*GdisI;
data.DAI = wi*AdisI;
data.DGP = (1-wi)*GdisP;
data.DAP = wi*AdisP;
end

function model = fitPbaoModel(qG,qA,RG,RA,DG,DA)
%FITPBAOMODEL 拟合一组PBAO码率模型和失真模型。
geometryRate = fitPowerRate(qG,RG);
attributeRate = fitPowerRate(qA,RA);
geometryDistortion = polyfit(qG(:),DG(:),1);
attributeDistortion = polyfit(qA(:),DA(:),1);

model.r1 = geometryRate.a;
model.r2 = -geometryRate.b;
model.r3 = attributeRate.a;
model.r4 = -attributeRate.b;
model.r5 = geometryRate.c+attributeRate.c;
model.d1 = geometryDistortion(1);
model.d2 = attributeDistortion(1);
model.d3 = geometryDistortion(2)+attributeDistortion(2);
end

function curve = fitPowerRate(qstep,rate)
%FITPOWERRATE 使用非线性最小二乘拟合码率曲线a*q^(-b)+c。
qstep = qstep(:);
rate = rate(:);
logFit = polyfit(log(qstep),log(rate),1);
startPoint = [exp(logFit(2)),max(-logFit(1),0.01),0];
fitType = fittype('a*(x^(-b))+c', ...
    'independent','x','dependent','z');
options = fitoptions('Method','NonlinearLeastSquares', ...
    'Lower',[0,0,-inf],'StartPoint',startPoint,'Display','Off');
curve = fit(qstep,rate,fitType,options);
end

function [geometryQP,attributeQP,geometryStep,attributeStep] = ...
    predictQp(model,targetRate,mode,minGeometryStep,minAttributeStep)
%PREDICTQP 根据目标码率搜索拉格朗日乘子，并映射为整数QP。
%
% S/I模式从固定lambda区间搜索；P模式按照原代码，先由I帧量化
% 步长确定lambda下界，再处理几何Qstep大于属性Qstep的边界情况。
% 每个连续Qstep最终映射到QP表中距离最近的整数QP。
[qpList,qstepList] = qpTable();
count = numel(targetRate);
geometryQP = zeros(count,1);
attributeQP = zeros(count,1);
geometryStep = zeros(count,1);
attributeStep = zeros(count,1);

for point = 1:count
    if mode == "P"
        lambdaG = -model.d1/(minGeometryStep(point)^(model.r2-1) ...
            *model.r1*model.r2);
        lambdaA = -model.d2/(minAttributeStep(point)^(model.r4-1) ...
            *model.r3*model.r4);
        lambdaMin = max(lambdaG,lambdaA);
    else
        lambdaMin = 1e-5;
    end
    lambdaMax = 10;
    lambda = lambdaMin;

    for iteration = 1:50
        qG = (-model.d1/(lambda*model.r1*model.r2)) ...
            ^(1/(model.r2-1));
        qA = (-model.d2/(lambda*model.r3*model.r4)) ...
            ^(1/(model.r4-1));
        currentRate = model.r1*qG^model.r2 + ...
            model.r3*qA^model.r4 + model.r5;
        oldLambda = lambda;

        if mode == "P"
            [~,gIndex] = min(abs(qstepList-qG));
            [~,aIndex] = min(abs(qstepList-qA));
            if qstepList(gIndex)>qstepList(aIndex) && gIndex>1
                lambdaMax = min(lambdaMax,-model.d1/( ...
                    qstepList(gIndex-1)^(model.r2-1)*model.r1*model.r2));
            end
        elseif qG >= qA
            lambdaMax = min(lambdaMax,-model.d1/( ...
                qG^(model.r2-1)*model.r1*model.r2));
        end

        if currentRate > targetRate(point)
            lambdaMin = lambda;
        else
            lambdaMax = lambda;
        end
        lambda = sqrt(lambdaMin*lambdaMax);
        if abs(oldLambda-lambda) < 1e-5
            break;
        end
    end

    qG = (-model.d1/(lambda*model.r1*model.r2))^(1/(model.r2-1));
    qA = (-model.d2/(lambda*model.r3*model.r4))^(1/(model.r4-1));
    [~,gIndex] = min(abs(qstepList-qG));
    [~,aIndex] = min(abs(qstepList-qA));
    geometryQP(point) = qpList(gIndex);
    attributeQP(point) = qpList(aIndex);
    geometryStep(point) = qstepList(gIndex);
    attributeStep(point) = qstepList(aIndex);
end
end

function qstep = qpToStep(qp,qpList,qstepList)
%QPTOSTEP 将输入的整数QP逐个转换为论文模型使用的量化步长Qstep。
qstep = zeros(numel(qp),1);
for index = 1:numel(qp)
    qstep(index) = qstepList(qpList==qp(index));
end
end

function [qpList,qstepList] = qpTable()
%QPTABLE 给出原代码使用的QP=5:51与Qstep精确对应关系。
qpList = (5:51)';
qstepList = [1.125,1.25,1.4062,1.5938,1.7812,2,2.25,2.5, ...
    2.8125,3.1875,3.56255,4,4.5,5,5.625,6.375,7.125,8,9,10, ...
    11.25,12.75,14.25,16,18,20,22.5,25.5,28.5,32,36,40,45, ...
    51,57,64,72,80,90,102,114,128,144,160,180,204,228]';
end
