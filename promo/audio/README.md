# 《周六，东岸见》音色来源

[VSCO 2 Community Edition](https://versilian-studios.com/vsco-community/) · Versilian Studios 与贡献者 · [CC0 1.0](https://github.com/sgossner/VSCO-2-CE/blob/440300901dfe9275fd84e0b7763af1f8443ae62e/LICENSE)。此目录里的 FLAC 沿用 CC0。旋律、编排和混音见上一级的 Score.py。

- [Keys / Upright Nr1](https://github.com/sgossner/VSCO-2-CE/tree/440300901dfe9275fd84e0b7763af1f8443ae62e/Keys/Upright%20Nr1) 中 pp 力度、RR1 的 C2 至 C5 与 G2 至 G5。
- [Strings / Cello Section / susvib](https://github.com/sgossner/VSCO-2-CE/tree/440300901dfe9275fd84e0b7763af1f8443ae62e/Strings/Cello%20Section/susvib) 中 A2、D2 的 v1_1。

每份录音保留开头最多 6 秒。源文件与本目录的文件同名，扩展名是 wav。以下命令为制作音色时的转换参数，生成短片无需联网或重新下载。

```sh
ffmpeg -i "$name.wav" -t 6 -af 'highpass=f=42,lowpass=f=9000,volume=10dB' -ar 32000 -ac 2 -sample_fmt s16 -compression_level 8 "$name.flac"
```
