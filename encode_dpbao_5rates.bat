
@echo off 
set sequence_list=loot longdress redandblack soldier
for %%s in (%sequence_list%) do (
for /l %%i in (1,1,5) do (
PccAppEncoder.exe "--configurationFolder=cfg/" "--config=cfg/common/ctc-common.cfg" "--config=cfg/condition/ctc-all-intra.cfg"  "--config=cfg/sequence/%%s_vox10.cfg"  "--config=cfg/rate/%%s/Ic-r%%i.cfg" "--geometryConfig=hm/ctc-hm-geometry-ai-%%s-r%%i.cfg" "--attributeConfig=hm/ctc-hm-attribute-ai-%%s-r%%i.cfg" "--uncompressedDataFolder=ply/" "--frameCount=32" "--reconstructedDataPath=data/DPBAO/%%s/%%s_dpbao32_r%%i_rec_%%04d.ply" "--compressedStreamPath=data/DPBAO/%%s/%%s_dpbao32_r%%i.bin" "--keepIntermediateFiles=1" "--apply3dMotionCompensation=1" >data/DPBAO/%%s/%%s_dpbao32_r%%i.txt)
)  