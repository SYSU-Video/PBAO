@echo off 
set sequence_list=loot
for %%s in (%sequence_list%) do (
for /l %%i in (1,1,5) do (
PccAppEncoder.exe "--configurationFolder=cfg/" "--config=cfg/common/ctc-common.cfg" "--config=cfg/condition/ctc-all-intra.cfg"  "--config=cfg/sequence/%%s_vox10.cfg"  "--config=cfg/rate/ctc-r%%i.cfg" "--uncompressedDataFolder=ply/" "--frameCount=32" "--reconstructedDataPath=data/VPCC/%%s/%%s_vpcc32_r%%i_rec_%%04d.ply" "--compressedStreamPath=data/VPCC/%%s/%%s_vpcc32_r%%i.bin" "--keepIntermediateFiles=1" "--apply3dMotionCompensation=1" >data/VPCC/%%s/%%s_vpcc32_r%%i.txt)
)  