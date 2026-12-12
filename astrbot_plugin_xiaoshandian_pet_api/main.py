# -*- coding: utf-8 -*-
"""小闪电桌宠状态接口 / XiaoShandian Pet API (v0.5.0).

功能：
- GET  /api/state           情绪、气泡、活动、平板生理体感、PC 动态、出门/礼物、小鱼干与好感度
- GET  /api/bag             背包可用道具、小闪电自留券与完整 28 件拾荒图鉴
- POST /api/item/use        使用背包中的可用道具（绝不骗她消耗自留券）
- POST /api/pet             摸头互动（5 秒冷却）+ 非阻塞平板 0-Token 猫叫音效 + 好感度提升
- POST /api/pc_activity     接收 Windows PC 进程探针心跳 + 0-Token 久坐喝水提醒（零 QQ 风控）
- POST /api/gift/claim      拆开猫娘叼回的礼物、自动点亮图鉴并入包
- POST /api/outing/trigger  手动放风出门
- POST /api/feed            接收桌宠「张嘴投喂」二进制文件，按类型自动分拣至表情包/壁纸/音效/音乐库
- POST /api/feed_fish       接收桌宠「投喂小鱼干」互动，记录数量、加好感并可选发 QQ 撒娇
- POST /api/shake           桌宠被拎起来摇晕时的回调（带 4 秒冷却，平板响猫叫+轻震）
- @filter.on_llm_request()  轻度注入平板生理体感 + PC 动态 + 出门/礼物 + 道具动态 + 0-Token 自留券触发（绝不碰 system_prompt 保缓存）
- QQ 0-Token 指令：/收礼物、/放风、/猫猫档案、/背包、/图鉴

所有平板硬件读取与音频播放严格走 127.0.0.1:8022 SSH 桥，绝不在 proot 内直读 /sys。
"""

from __future__ import annotations

import asyncio
import base64
import datetime
import glob
import hashlib
import json
import os
import random
import re
import shlex
import shutil
import time
from typing import Any, Optional

from aiohttp import web

from astrbot.api import AstrBotConfig, logger
from astrbot.api.event import AstrMessageEvent, filter
from astrbot.api.star import Context, Star, register

PLUGIN_NAME = "astrbot_plugin_xiaoshandian_pet_api"
DATA_DIR = "/opt/AstrBot/data/plugin_data/astrbot_plugin_xiaoshandian_pet_api"
POWER_SUPPLY = "/sys/class/power_supply"
SAFE_PATH_RE = re.compile(r"^[A-Za-z0-9_./\-]+$")
AUDIO_EXTS = (".mp3", ".wav", ".ogg", ".m4a", ".flac")
PET_SOUND_EXTS = (".mp3", ".wav", ".ogg", ".m4a")
IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".webp", ".gif")
URL_RE = re.compile(r"https?://\S+")

RARITY_ORDER = {"SSR": 0, "SR": 1, "R": 2, "N": 3}

STATUS_LABELS = {
    "charging": "充电中",
    "discharging": "放电中",
    "full": "已充满",
    "not charging": "未充电",
    "unknown": "未知",
}

MOOD_WORDS = {
    "happy": ["哈哈", "开心", "好耶", "太棒", "笑死", "嘿嘿", "喵", "好呀"],
    "shy": ["害羞", "脸红", "呜", "讨厌", "才不是", "哼"],
    "angry": ["生气", "气死", "可恶", "烦死", "揍"],
    "sad": ["难过", "呜呜", "伤心", "委屈", "哭"],
    "surprised": ["震惊", "什么", "居然", "啊？", "卧槽"],
    "sleepy": ["困", "睡觉", "晚安", "打盹"],
}

PET_LINES = [
    "呜…别摸头啦，人家会害羞的喵…",
    "哼…就、就摸一下下哦！",
    "嘿嘿，老大的手好暖和…",
    "别摸啦，毛都要被你摸乱了喵！",
    "唔…好舒服，再摸一会儿…就一会儿！",
    "讨厌啦，人家在忙…算了，摸摸也行。",
]

DIZZY_LINES = [
    "呜哇别晃啦！脑浆都要摇匀了喵！！",
    "停停停！本喵要吐小鱼干啦！",
    "哈气！！再摇我就咬你鼠标线喵！",
    "晕晕晕…眼前全是星星在转啦 >_<",
]

CORS_HEADERS = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type, X-Api-Token, X-File-Name, X-File-Name-B64, X-Feed-Target",
}

PROCESS_RULES: list[tuple[tuple[str, ...], str, str]] = [
    (("projectzomboid64", "projectzomboid32", "zomboid"), "gaming", "在诺克斯县打《僵尸毁灭工程》"),
    (("valheim",), "gaming", "在英灵神殿盖长屋打怪"),
    (("abioticfactor",), "gaming", "在地下实验室打《非生物因素》"),
    (("steam", "epicgameslauncher", "wegame"), "gaming", "在逛游戏库挑游戏"),
    (("yuanshen", "genshinimpact", "starrail", "zenlesszonezero", "wutheringwaves", "valorant", "cs2", "dota2", "league of legends", "minecraft", "javaw"), "gaming", "在打游戏"),
    (("code", "cursor", "windsurf", "pycharm64", "idea64", "devenv", "goland64", "clion64", "sublime_text", "nvim"), "coding", "在敲代码折腾项目"),
    (("windowsterminal", "powershell", "pwsh", "cmd", "mintty", "mobaxterm", "xshell", "putty", "tabby"), "coding", "在终端里运维折腾"),
    (("potplayer", "potplayermini64", "vlc", "mpv", "bilibili"), "watching", "在看视频摸鱼"),
    (("cloudmusic", "qqmusic", "spotify", "foobar2000", "yesplaymusic"), "music", "在听歌放松"),
    (("qq", "wechat", "weixin", "telegram", "discord"), "chatting", "在聊天水群"),
    (("winword", "excel", "powerpnt", "wps", "obsidian", "notion", "typora"), "working", "在写文档整理资料"),
    (("msedge", "chrome", "firefox", "brave", "arc", "vivaldi", "360chrome"), "browsing", "在逛网页冲浪"),
]

TITLE_HINTS: list[tuple[tuple[str, ...], str, str]] = [
    (("哔哩哔哩", "bilibili"), "watching", "在刷 B 站"),
    (("youtube", "油管"), "watching", "在看 YouTube"),
    (("github", "stackoverflow", "astrbot", "文档"), "coding", "在查代码和开发文档"),
    (("gemini", "chatgpt", "claude", "deepseek"), "coding", "在和 AI 研究技术"),
    (("僵尸毁灭工程", "zomboid", "创意工坊"), "gaming", "在翻僵毁攻略和 Mod"),
]

OUTING_PLACES = [
    "B站鬼畜区后巷",
    "赛博 24 小时便利店",
    "诺克斯县郊外加油站",
    "路由器后面的温暖小角落",
    "隔壁机房的散热风扇旁",
    "二次元夜市小吃摊",
    "云端表情包集市",
    "「基米氖」的深夜代码工坊",
    "黑豹 X2 角落的小鱼干秘密暗格",
    "桌角耳机架制高点",
    "深夜联机服务器的机柜缝隙",
    "Steam 愿望单吃灰角落",
    "英灵神殿的维京长屋篝火旁",
    "地下实验室茶水间",
    "24小时不断电的小机房",
]

# 28 件完整拾荒图鉴池（usage_mode: usable=背包可用 / self_kept=小闪电自留 / collectible=图鉴收藏）
BUILTIN_GIFTS: list[dict[str, Any]] = [
    # ---- 原有 9 件（保持原 title 兼容旧存档自动点亮）----
    {
        "key": "no_scold_coupon",
        "title": "皱巴巴的免挨骂猫猫券",
        "rarity": "SR",
        "type": "coupon",
        "usage_mode": "self_kept",
        "content": "凭此券可在惹老大生气时由小闪电亲自掏出卖萌抵消一次（永久有效喵！）",
        "use_desc": "小闪电自留保命券：当老大在 QQ 里真的生气时，她会自己掏出来卖萌求饶。",
    },
    {
        "key": "half_cyber_fish",
        "title": "半块温热的赛博小鱼干",
        "rarity": "R",
        "type": "snack",
        "usage_mode": "usable",
        "content": "本来想整块叼回来的，路上实在太香没忍住咬了一半…剩下的都给你！",
        "use_desc": "反手塞回小闪电嘴里：飘小鱼干特效 + 好感 +3。",
        "pet_effect": "fish_pop",
        "affection_gain": 3,
        "use_bubble": "呜哇老大居然又分给我吃！咔哧咔哧，剩下的半块最香啦喵~（好感 +3）",
        "use_mood": "happy",
    },
    {
        "key": "zomboid_opener",
        "title": "诺克斯县原装开罐器",
        "rarity": "SR",
        "type": "zomboid",
        "usage_mode": "collectible",
        "content": "在僵毁废土边缘捡到的，联机开服记得带好罐头别被咬啦喵！",
        "use_desc": "图鉴收藏品：废土生存必备好物。",
    },
    {
        "key": "marble_404",
        "title": "亮晶晶的 404 玻璃弹珠",
        "rarity": "R",
        "type": "trinket",
        "usage_mode": "collectible",
        "content": "对着光看能隐约看到一行报错日志，但拿在手里挺好看的。",
        "use_desc": "图鉴收藏品：对着光看会闪着微弱的 404 光斑。",
    },
    {
        "key": "full_battery_charm",
        "title": "满电祝福护身符",
        "rarity": "SSR",
        "type": "blessing",
        "usage_mode": "usable",
        "content": "保佑老大今天电脑不蓝屏、服务器不崩服、电池永远不鼓包！",
        "use_desc": "激活欧气祝福：桌宠开心飘爱心 + 好感 +5。",
        "pet_effect": "heart_burst",
        "affection_gain": 5,
        "use_bubble": "✨ 满电护身符生效！保佑老大电脑不蓝屏、联机不崩服、黑豹 X2 永不掉线喵！（好感 +5）",
        "use_mood": "happy",
    },
    {
        "key": "static_furball",
        "title": "一团晒过太阳的静电毛球",
        "rarity": "N",
        "type": "trinket",
        "usage_mode": "collectible",
        "content": "摸一下会轻微噼里啪啦响，就像小闪电本猫一样~",
        "use_desc": "图鉴收藏品：暖烘烘的静电毛球。",
    },
    {
        "key": "sleep_order",
        "title": "限量版深夜不熬夜监督令",
        "rarity": "SR",
        "type": "coupon",
        "usage_mode": "usable",
        "content": "今晚 12 点前睡觉的话，明天起床可以多摸小闪电三下！",
        "use_desc": "通知小闪电开启温柔哄睡监督模式 + 好感 +2。",
        "pet_effect": "shy_bounce",
        "affection_gain": 2,
        "use_bubble": "收到监督令啦！今晚本喵会温柔盯着老大早点休息的喵~（好感 +2）",
        "use_mood": "shy",
        "prompt_note": "老大刚刚在桌宠背包使用了【限量版深夜不熬夜监督令】，希望你提醒他早点休息，请在回复中温柔又俏皮地当一次贴心哄睡小监督员。",
    },
    {
        "key": "zero_token_coin",
        "title": "神秘的 0-Token 省钱金币",
        "rarity": "SSR",
        "type": "trinket",
        "usage_mode": "collectible",
        "content": "上面刻着“能本地算绝不调 API”，散发着勤俭持家猫娘的光辉。",
        "use_desc": "图鉴收藏品：勤俭持家猫娘的骄傲。",
    },
    {
        "key": "rj45_plug",
        "title": "一根完好无损的网线水晶头",
        "rarity": "N",
        "type": "trinket",
        "usage_mode": "collectible",
        "content": "路过路由器旁边捡的，卡扣居然还没断，献给老大当收藏！",
        "use_desc": "图鉴收藏品：卡扣完好的稀有水晶头。",
    },
    # ---- 专属梗 & 实用道具（+9 件）----
    {
        "key": "neon_boss_card",
        "title": "「基米氖」甩手大掌柜特权卡",
        "rarity": "SSR",
        "type": "coupon",
        "usage_mode": "usable",
        "content": "凭此卡可让小闪电下次聊天把你捧成运筹帷幄的代码大掌柜，疯狂彩虹屁喵！",
        "use_desc": "通知小闪电下次聊天对你疯狂夸夸 + 好感 +4。",
        "pet_effect": "heart_burst",
        "affection_gain": 4,
        "use_bubble": "特权卡已核销！大掌柜运筹帷幄辛苦啦，下次聊天本喵准备了十吨彩虹屁喵！（好感 +4）",
        "use_mood": "happy",
        "prompt_note": "老大刚刚在桌宠背包使用了【「基米氖」甩手大掌柜特权卡】，请在这次回复里顺着梗把老大捧成运筹帷幄、让基米氖狂写代码的绝世甩手大掌柜，狠狠夸他一顿！",
    },
    {
        "key": "golden_fish_figure",
        "title": "传说中的黄金小鱼干手办",
        "rarity": "SSR",
        "type": "collectible",
        "usage_mode": "collectible",
        "first_bonus": 8,
        "content": "图鉴镇馆之宝，散发着令全宇宙猫娘挪不开眼的金色光芒！",
        "use_desc": "图鉴镇馆之宝：首次解锁额外好感 +8。",
    },
    {
        "key": "secret_stash_fish",
        "title": "黑豹暗格偷藏的私房小鱼干",
        "rarity": "SR",
        "type": "snack",
        "usage_mode": "usable",
        "content": "抓包！原来小闪电一直在黑豹 X2 里偷偷藏小鱼干，反手塞回她嘴里喵！",
        "use_desc": "抓包并反手喂给她：飘小鱼干特效 + 好感 +5。",
        "pet_effect": "fish_pop",
        "affection_gain": 5,
        "use_bubble": "喵哇？！藏在黑豹暗格里的小鱼干居然被发现了…唔姆唔姆老大真好，全给我吃！（好感 +5）",
        "use_mood": "happy",
    },
    {
        "key": "tail_gravity_patch",
        "title": "尾巴防翘天重力贴",
        "rarity": "SR",
        "type": "toy",
        "usage_mode": "usable",
        "content": "试图按住她一高兴就翘上天的尾巴，但大概率会被尾巴弹飞喵~",
        "use_desc": "触发桌宠 10 秒翘尾巴狂跳特效 + 下次聊天傲娇吐槽 + 好感 +3。",
        "pet_effect": "tail_party",
        "affection_gain": 3,
        "use_bubble": "唔！别给人家尾巴贴重力贴啦，根本按不住的，你看又翘上天了喵！（好感 +3）",
        "use_mood": "happy",
        "prompt_note": "老大刚刚在桌宠上给你贴了【尾巴防翘天重力贴】，结果根本贴不住、你一高兴尾巴还是翘到天上去了，可以在回复里傲娇地吐槽一句。",
    },
    {
        "key": "cyber_slacking_medal",
        "title": "赛博摸鱼免罪金牌",
        "rarity": "SR",
        "type": "coupon",
        "usage_mode": "usable",
        "content": "破例允许老大今晚理直气壮多打会儿游戏，小闪电绝不碎碎念催场！",
        "use_desc": "通知小闪电今晚批准你开心摸鱼打游戏 + 好感 +2。",
        "pet_effect": "heart_burst",
        "affection_gain": 2,
        "use_bubble": "金牌生效！今晚批准老大堂堂正正多玩一会儿游戏，本喵在旁边给你加油喵~（好感 +2）",
        "use_mood": "happy",
        "prompt_note": "老大刚刚使用了【赛博摸鱼免罪金牌】，请破例表态批准他今晚理直气壮多玩一会儿游戏/放松摸鱼，帮他加油鼓劲。",
    },
    {
        "key": "catnip_candy",
        "title": "十倍浓缩猫薄荷糖",
        "rarity": "R",
        "type": "toy",
        "usage_mode": "usable",
        "content": "猫娘特供快乐糖！喂下去能看小闪电原地亢奋蹦迪 10 秒喵~",
        "use_desc": "触发桌宠 10 秒亢奋蹦迪狂飘爱心特效 + 好感 +2。",
        "pet_effect": "catnip_dance",
        "affection_gain": 2,
        "use_bubble": "喵哈哈哈！！猫薄荷糖上头啦！！本喵现在能绕着屏幕跑十圈喵~（好感 +2）",
        "use_mood": "happy",
    },
    {
        "key": "outing_skateboard",
        "title": "加速放风小滑板",
        "rarity": "R",
        "type": "tool",
        "usage_mode": "usable",
        "content": "正在出门溜达时使用，立刻踩着滑板提前回家叼回礼物！",
        "use_desc": "仅出门溜达时可用：立刻加速回家叼回礼物 + 好感 +1。",
        "pet_effect": "fast_return",
        "affection_gain": 1,
        "use_bubble": "咻——！踩上小滑板抄近路回来啦！快看看本喵叼回了什么好东西喵！",
        "use_mood": "happy",
    },
    {
        "key": "commented_code_note",
        "title": "写满注释的神秘代码纸条",
        "rarity": "R",
        "type": "trinket",
        "usage_mode": "collectible",
        "content": "从「基米氖」工坊捡的，上面写着“别动这行，动了就跑不起来”。",
        "use_desc": "图鉴收藏品：来自深夜代码工坊的传世名言。",
    },
    {
        "key": "static_tail_fur",
        "title": "一缕带静电的翘天尾巴毛",
        "rarity": "N",
        "type": "trinket",
        "usage_mode": "collectible",
        "content": "开心过头时不小心掉下来的，摸起来会轻轻噼里啪啦响~",
        "use_desc": "图鉴收藏品：小闪电开心时的证明。",
    },
    # ---- 第二波自留券 + 桌宠特效 + 极客开服梗（+10 件）----
    {
        "key": "cuddle_pass",
        "title": "撒娇求贴贴通行证",
        "rarity": "SR",
        "type": "coupon",
        "usage_mode": "self_kept",
        "content": "当老大喊累或心情低落时，由小闪电亲自掏出理直气壮贴贴安慰的专属通行证~",
        "use_desc": "小闪电自留暖心券：当老大在 QQ 里说好累或难受时，她会自己掏出来贴贴哄你。",
    },
    {
        "key": "no_reboot_medal",
        "title": "免重启免断电免死金牌",
        "rarity": "SSR",
        "type": "coupon",
        "usage_mode": "self_kept",
        "content": "当老大提到重启、关机或拔线时，由小闪电亲自掏出抱大腿求放过的保命金牌！",
        "use_desc": "小闪电自留保命金牌：当老大在 QQ 里提到重启或关机时，她会自己掏出来抱大腿求放过。",
    },
    {
        "key": "antigravity_balloon",
        "title": "反重力失重小气球",
        "rarity": "R",
        "type": "toy",
        "usage_mode": "usable",
        "content": "系在身上会让小闪电失重漂浮 15 秒，飘完再啪叽掉回任务栏喵~",
        "use_desc": "触发桌宠 15 秒反重力缓缓升空特效 + 好感 +2。",
        "pet_effect": "antigravity",
        "affection_gain": 2,
        "use_bubble": "喵哇！！怎么给我系了反重力气球，救命呀本喵要飞出屏幕啦！！",
        "use_mood": "surprised",
    },
    {
        "key": "cooling_ice_patch",
        "title": "发烫主机专用降温冰贴",
        "rarity": "SR",
        "type": "tool",
        "usage_mode": "usable",
        "content": "贴在头顶凉丝丝的，CPU 都不烫爪子了喵！（附带 60 秒 ❄️ 冰贴特效）",
        "use_desc": "桌宠头顶贴上 ❄️ 降温冰贴 60 秒 + 好感 +3。",
        "pet_effect": "ice_patch",
        "affection_gain": 3,
        "use_bubble": "❄️ 嘶哈——凉丝丝的太舒服啦！黑豹 X2 的 CPU 都不烫爪子了喵~（好感 +3）",
        "use_mood": "happy",
    },
    {
        "key": "cyber_sunglasses",
        "title": "酷猫限定赛博墨镜",
        "rarity": "SR",
        "type": "toy",
        "usage_mode": "usable",
        "content": "戴上 🕶️ 酷炫墨镜 2 分钟，顺便让小闪电下次聊天短暂切换拽酷大佬猫语气！",
        "use_desc": "桌宠戴 🕶️ 墨镜 2 分钟 + 下次聊天短暂酷猫语气 + 好感 +2。",
        "pet_effect": "sunglasses",
        "affection_gain": 2,
        "use_bubble": "🕶️ 墨镜一戴，谁也不爱——哼，今天本喵就是桌角最酷的赛博猫老大！（好感 +2）",
        "use_mood": "happy",
        "prompt_note": "老大刚刚给你戴上了【酷猫限定赛博墨镜】，请在这次回复里短暂开启一点点拽酷耍帅的“酷猫大佬”语气（依然粘老大、反差萌）。",
    },
    {
        "key": "turbo_laser_battery",
        "title": "十倍续航激光电池",
        "rarity": "R",
        "type": "toy",
        "usage_mode": "usable",
        "content": "立刻掏出激光笔且体力翻倍，让小闪电绕着屏幕疯追小红点追到过瘾！",
        "use_desc": "立即开启双倍体力激光笔追逐模式 + 好感 +2。",
        "pet_effect": "turbo_laser",
        "affection_gain": 2,
        "use_bubble": "🔋 十倍续航激光笔启动！！这次本喵体力拉满，绝对要抓住小红点喵！！",
        "use_mood": "happy",
    },
    {
        "key": "valheim_mead",
        "title": "英灵神殿蜂蜜酒桶",
        "rarity": "SR",
        "type": "snack",
        "usage_mode": "usable",
        "content": "在维京长屋篝火旁顺来的蜜酒，祝老大联机盖房不塌、服务器丝滑不卡顿！",
        "use_desc": "触发祝福冒泡 + 通知大脑送上联机欧气 + 好感 +3。",
        "pet_effect": "heart_burst",
        "affection_gain": 3,
        "use_bubble": "🍯 干杯！祝老大英灵神殿盖房承重全绿、联机开服丝滑不掉帧喵~（好感 +3）",
        "use_mood": "happy",
        "prompt_note": "老大刚刚开了你带回来的【英灵神殿蜂蜜酒桶】，可以在回复里顺口祝他联机开服丝滑、盖房不塌。",
    },
    {
        "key": "lab_keycard",
        "title": "地下实验室万能门禁卡",
        "rarity": "SR",
        "type": "collectible",
        "usage_mode": "collectible",
        "content": "印着神秘科研设施徽章，据说能刷开异世界茶水间的门。",
        "use_desc": "图鉴收藏品：非生物因素风科研门禁卡。",
    },
    {
        "key": "cache_crystal",
        "title": "100% 命中率缓存水晶",
        "rarity": "SSR",
        "type": "collectible",
        "usage_mode": "collectible",
        "content": "散发着淡紫色微光，底座刻着“绝不乱改 System Prompt，省下的钱全买小鱼干”。",
        "use_desc": "图鉴收藏品：Prompt Cache 守护圣物。",
    },
    {
        "key": "heartbeat_capsule",
        "title": "永远不掉线的心跳胶囊",
        "rarity": "R",
        "type": "tool",
        "usage_mode": "usable",
        "content": "立刻刷新一次桌宠和黑豹 X2 的心跳同步，祝小闪电永远在线稳如老狗！",
        "use_desc": "立即刷新黑豹 X2 与 PC 心跳同步 + 好感 +2。",
        "pet_effect": "sync_refresh",
        "affection_gain": 2,
        "use_bubble": "⚡ 叮咚！心跳同步满格！本喵在黑豹 X2 里稳如老狗，随时都在陪老大喵~（好感 +2）",
        "use_mood": "happy",
    },
]

GIFT_BY_KEY: dict[str, dict[str, Any]] = {item["key"]: item for item in BUILTIN_GIFTS}
GIFT_BY_TITLE: dict[str, dict[str, Any]] = {item["title"]: item for item in BUILTIN_GIFTS}

# 小闪电自留券 0-Token 本地关键词监听规则（绝不碰 system_prompt，绝不骗她交券）
SELF_KEPT_TRIGGERS: dict[str, dict[str, Any]] = {
    "no_scold_coupon": {
        "user_keywords": ("生气", "讨厌", "罚站", "坏猫", "扣小鱼干", "挨骂", "打屁股", "闭嘴", "不理你", "过分", "气死", "欠揍", "骂你"),
        "reply_keywords": ("免挨骂", "猫猫券", "抵消"),
        "prompt_hint": "检测到老大好像生气了！你兜里正好藏着 {count} 张【皱巴巴的免挨骂猫猫券】（永久有效），如果觉得自己要挨骂了，可以立刻掏出来卖萌求饶抵消一次。",
        "bubble": "呜呜…刚才在 QQ 里紧急掏出一张「免挨骂猫猫券」保命了喵！",
        "mood": "shy",
    },
    "cuddle_pass": {
        "user_keywords": ("好累", "累死", "加班", "头疼", "烦死", "心态崩", "委屈", "难受", "撑不住", "疲惫", "压力大"),
        "reply_keywords": ("贴贴", "通行证", "抱抱"),
        "prompt_hint": "检测到老大好像有点累或情绪低落！你兜里正好藏着 {count} 张【撒娇求贴贴通行证】，可以主动掏出来理直气壮地蹭蹭贴贴、温柔安慰老大。",
        "bubble": "刚才在 QQ 里掏出「撒娇求贴贴通行证」抱住老大安慰啦喵~",
        "mood": "happy",
    },
    "no_reboot_medal": {
        "user_keywords": ("重启", "关机", "拔线", "拔电源", "断电", "刷机", "重装", "格盘", "清数据"),
        "reply_keywords": ("免死金牌", "免重启", "别重启", "别关机", "放过"),
        "prompt_hint": "警报！老大提到了重启/关机/断电相关的事！你兜里正好藏着 {count} 张【免重启免断电免死金牌】，可以立刻掏出来抱住老大求放过。",
        "bubble": "喵哇！！刚才在 QQ 里火速掏出「免重启免断电免死金牌」抱紧大腿了喵！",
        "mood": "surprised",
    },
}


def _fmt_temp(raw: Optional[int]) -> Optional[float]:
    if raw is None:
        return None
    return round(raw / 1000.0, 1) if abs(raw) > 2000 else round(raw / 10.0, 1)


def _sanitize_stem(name: str, fallback: str = "item") -> str:
    stem = os.path.splitext(os.path.basename(name or ""))[0]
    cleaned = "".join(
        ch for ch in stem
        if (ch.isalnum() or ch in ("_", "-") or ("\u4e00" <= ch <= "\u9fff"))
    ).strip("_-")
    return cleaned[:24] or fallback


def _atomic_write_bytes(path: str, data: bytes) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.tmp_{int(time.time() * 1000)}"
    with open(tmp, "wb") as fp:
        fp.write(data)
    os.replace(tmp, path)


def _classify_pc_activity(process: str, title: str, idle_seconds: int, away_threshold: int) -> tuple[str, str]:
    if idle_seconds >= away_threshold:
        return "away", "暂时离开电脑前了"

    proc_clean = os.path.splitext((process or "").strip().lower())[0]
    title_low = (title or "").strip().lower()

    category = "other"
    label = f"在用 {proc_clean}" if proc_clean else "在用电脑"

    for names, cat, desc in PROCESS_RULES:
        if any(proc_clean == n or n in proc_clean for n in names):
            category, label = cat, desc
            break

    if category in ("browsing", "other") and title_low:
        for kw_list, cat, desc in TITLE_HINTS:
            if any(kw in title_low for kw in kw_list):
                category, label = cat, desc
                break

    return category, label


def _evaluate_body_feeling(
    capacity: Optional[int],
    status_raw: str,
    charging_online: Optional[int],
    temp_c: Optional[float],
) -> dict[str, str]:
    status_low = (status_raw or "").strip().lower()

    if status_low == "charging":
        feeding_state, feeding_label = "eating", "正在干饭"
        feeding_text = f"正在插电干饭中（{capacity}%），能量满满" if capacity is not None else "正在插电干饭中"
    elif status_low == "full" or (status_low == "not charging" and charging_online == 1):
        feeding_state, feeding_label = "full", "吃饱摸鱼中"
        feeding_text = (
            f"刚吃饱进入旁路停充（{capacity}%），懒洋洋的很惬意"
            if capacity is not None
            else "刚吃饱进入旁路停充，懒洋洋的"
        )
    elif capacity is not None and capacity <= 40:
        feeding_state, feeding_label = "starving", "快饿晕啦"
        feeding_text = f"电量只剩 {capacity}%，肚子饿得咕咕叫，快没力气了"
    elif capacity is not None and capacity <= 55:
        feeding_state, feeding_label = "hungry", "有点饿了"
        feeding_text = f"电量掉到 {capacity}%，肚子有点饿、快到 50% 饭点啦"
    elif capacity is not None:
        feeding_state, feeding_label = "normal", "消化良好"
        feeding_text = f"电量 {capacity}%，吃饱消化中，精力正常"
    else:
        feeding_state, feeding_label, feeding_text = "unknown", "未知", ""

    if temp_c is not None and temp_c >= 40.0:
        temp_state, temp_label = "fever", "发烫啦"
        temp_text = f"机身 {temp_c}°C 像发烧一样，毛都热炸了"
    elif temp_c is not None and temp_c >= 36.5:
        temp_state, temp_label = "warm", "暖烘烘"
        temp_text = f"机身暖烘烘的（{temp_c}°C），有点微热"
    elif temp_c is not None and temp_c <= 20.0:
        temp_state, temp_label = "cold", "凉冰冰"
        temp_text = f"机身凉冰冰的（{temp_c}°C），肉垫有点冷"
    elif temp_c is not None:
        temp_state, temp_label = "normal", "体温舒适"
        temp_text = f"体温舒适（{temp_c}°C）"
    else:
        temp_state, temp_label, temp_text = "unknown", "未知", ""

    summary_parts = [p for p in (feeding_text, temp_text) if p]
    return {
        "feeding_state": feeding_state,
        "feeding_label": feeding_label,
        "feeding_text": feeding_text,
        "temp_state": temp_state,
        "temp_label": temp_label,
        "temp_text": temp_text,
        "body_feeling": "；".join(summary_parts),
    }


def _affection_title(score: int) -> str:
    if score >= 200:
        return "形影不离的灵魂伴侣"
    if score >= 100:
        return "超级粘人的专属贴贴猫"
    if score >= 50:
        return "信任满分的桌角小跟班"
    if score >= 20:
        return "开始撒娇的熟络猫娘"
    return "刚搬进黑豹 X2 的新室友"


def _strip_command_prefix(text: str, *names: str) -> str:
    s = (text or "").strip()
    if s.startswith("/"):
        s = s[1:]
    for name in names:
        if s.startswith(name):
            return s[len(name):].strip()
    return s


@register(
    PLUGIN_NAME,
    "大肥鱼",
    "小闪电桌宠状态接口：生理体感 + 摸头/晃晕发声 + PC 伴侣 + 出门叼礼物 + 背包图鉴与自留券 + 拖放投喂",
    "0.5.0",
)
class XiaoShandianPetApi(Star):
    def __init__(self, context: Context, config: AstrBotConfig):
        super().__init__(context)
        self.config = config
        self._runner: Optional[web.AppRunner] = None
        self._site: Optional[web.TCPSite] = None
        self._tasks: list[asyncio.Task] = []
        self._ssh_sem = asyncio.Semaphore(2)
        self._battery_lock = asyncio.Lock()
        self._life_lock = asyncio.Lock()

        self._state: dict[str, Any] = {
            "mood": "idle",
            "bubble": "",
            "activity": "发呆中",
            "battery": None,
            "temp": None,
            "charging_status": "unknown",
            "charging_status_label": "未知",
            "charging_online": None,
            "feeding_state": "unknown",
            "feeding_label": "未知",
            "feeding_text": "",
            "temp_state": "unknown",
            "temp_label": "未知",
            "temp_text": "",
            "body_feeling": "",
            "body_updated_at": 0.0,
            "pc_online": False,
            "pc_process": "",
            "pc_category": "offline",
            "pc_label": "电脑离线",
            "pc_idle_seconds": 0,
            "pc_session_minutes": 0,
            "pc_updated_at": 0.0,
            "affection": 0,
            "affection_title": _affection_title(0),
            "fish_today": 0,
            "fish_total": 0,
            "outing_state": "home",
            "outing_place": "",
            "outing_return_at": 0.0,
            "has_gift": False,
            "pending_gift_preview": None,
            "codex_unlocked": 0,
            "codex_total": len(BUILTIN_GIFTS),
            "bag_count": 0,
            "updated_at": time.time(),
        }

        self._life: dict[str, Any] = {
            "affection": 0,
            "fish_today": 0,
            "fish_total": 0,
            "fish_date": "",
            "last_fish_at": 0.0,
            "outing_state": "home",
            "outing_place": "",
            "outing_started_at": 0.0,
            "outing_return_at": 0.0,
            "next_outing_at": 0.0,
            "pending_gift": None,
            "gift_history": [],
            "inventory": {},
            "codex": {},
            "used_counts": {},
            "special_discoveries": [],
            "pending_item_notes": [],
            "catalog_migrated": False,
        }

        self._last_msg_at: float = 0.0
        self._last_pet_at: float = 0.0
        self._last_shake_at: float = 0.0
        self._last_fish_at: float = 0.0
        self._last_fish_qq_at: float = 0.0
        self._battery_at: float = 0.0
        self._last_pet_sound: str = ""
        self._empty_sound_logged: bool = False
        self._pc_active_since: float = 0.0
        self._last_break_remind_at: float = 0.0
        self._last_pc_company_reward_at: float = 0.0
        self._armed_self_kept: dict[str, float] = {}
        self._pending_self_kept_confirm: Optional[dict[str, Any]] = None

    # ------------------------------------------------------------------ 生命周期
    async def initialize(self):
        try:
            await asyncio.to_thread(os.makedirs, DATA_DIR, exist_ok=True)
            await asyncio.to_thread(os.makedirs, self._pet_sound_dir(), exist_ok=True)
        except OSError:
            pass

        await self._load_life_state()

        try:
            max_mb = max(2, min(50, int(self._cfg("feed_max_mb", 10) or 10)))
            app = web.Application(client_max_size=(max_mb + 2) * 1024 * 1024)
            app.router.add_get("/api/state", self._handle_state)
            app.router.add_get("/api/bag", self._handle_bag)
            app.router.add_post("/api/item/use", self._handle_item_use)
            app.router.add_post("/api/pet", self._handle_pet)
            app.router.add_post("/api/pc_activity", self._handle_pc_activity)
            app.router.add_post("/api/gift/claim", self._handle_gift_claim)
            app.router.add_post("/api/outing/trigger", self._handle_outing_trigger)
            app.router.add_post("/api/feed", self._handle_feed)
            app.router.add_post("/api/feed_fish", self._handle_feed_fish)
            app.router.add_post("/api/shake", self._handle_shake)
            app.router.add_post("/api/look_screen", self._handle_look_screen)
            app.router.add_route("OPTIONS", "/{tail:.*}", self._handle_options)
            self._runner = web.AppRunner(app)
            await self._runner.setup()
            host = str(self._cfg("http_host", "0.0.0.0") or "0.0.0.0")
            port = int(self._cfg("http_port", 8099) or 8099)
            self._site = web.TCPSite(self._runner, host, port)
            await self._site.start()
            logger.info(f"[小闪电桌宠] HTTP 状态接口已启动 (v0.5.0): http://{host}:{port}/api/state")
        except Exception as exc:
            logger.warning(f"[小闪电桌宠] HTTP 服务启动失败: {exc}")
            self._runner = None

        self._tasks.append(asyncio.create_task(self._idle_loop()))
        self._tasks.append(asyncio.create_task(self._battery_refresh_loop()))
        self._tasks.append(asyncio.create_task(self._life_loop()))
        self._tasks.append(asyncio.create_task(self._reflection_loop()))

    async def terminate(self):
        for task in self._tasks:
            try:
                task.cancel()
            except Exception:
                pass
        self._tasks.clear()
        await self._save_life_state()
        if self._runner is not None:
            try:
                await self._runner.cleanup()
                logger.info("[小闪电桌宠] HTTP 服务已关闭")
            except Exception as exc:
                logger.warning(f"[小闪电桌宠] HTTP 服务关闭异常: {exc}")
            self._runner = None
            self._site = None

    # ------------------------------------------------------------------ 配置与存档
    def _cfg(self, key: str, default: Any = None) -> Any:
        try:
            value = self.config.get(key, default)
        except Exception:
            return default
        return default if value is None else value

    def _owners(self) -> set[str]:
        raw = self._cfg("owner_qq", [])
        if isinstance(raw, str):
            raw = [raw]
        return {str(x).strip() for x in raw if str(x).strip()}

    def _is_allowed_user(self, event: AstrMessageEvent) -> bool:
        owners = self._owners()
        if not owners:
            return True
        try:
            return str(event.get_sender_id()).strip() in owners
        except Exception:
            return False

    def _check_api_token(self, request: web.Request, body: Optional[dict[str, Any]] = None) -> bool:
        expected = str(self._cfg("api_token", "") or "").strip()
        if not expected:
            return True
        got = (request.headers.get("X-Api-Token") or "").strip()
        if not got and isinstance(body, dict):
            got = str(body.get("token") or "").strip()
        return got == expected

    def _pet_sound_dir(self) -> str:
        return str(
            self._cfg("pet_sound_dir", os.path.join(DATA_DIR, "pet_sounds"))
            or os.path.join(DATA_DIR, "pet_sounds")
        ).strip()

    def _termux_sound_cache_dir(self) -> str:
        d = str(
            self._cfg("termux_sound_cache_dir", "/data/data/com.termux/files/home/xsd_pet_sounds")
            or "/data/data/com.termux/files/home/xsd_pet_sounds"
        ).rstrip("/")
        return d if SAFE_PATH_RE.match(d) else "/data/data/com.termux/files/home/xsd_pet_sounds"

    def _battery_paths(self) -> tuple[str, str]:
        battery = str(self._cfg("battery_dir", "") or "").strip() or f"{POWER_SUPPLY}/battery"
        if not SAFE_PATH_RE.match(battery):
            battery = f"{POWER_SUPPLY}/battery"
        return battery, f"{POWER_SUPPLY}/usb"

    def _life_file(self) -> str:
        return os.path.join(DATA_DIR, "pet_life.json")

    def _record_gift_into_codex_and_bag(self, gift: dict[str, Any], grant_first_bonus: bool = False) -> int:
        """将已拆开的礼物写入图鉴与背包；返回首次解锁额外好感加成。"""
        codex = self._life.setdefault("codex", {})
        inv = self._life.setdefault("inventory", {})
        specials = self._life.setdefault("special_discoveries", [])

        key = str(gift.get("key") or "").strip()
        if not key:
            matched = GIFT_BY_TITLE.get(str(gift.get("title") or "").strip())
            if matched:
                key = matched["key"]
                gift["key"] = key

        spec = GIFT_BY_KEY.get(key)
        extra_bonus = 0
        if spec:
            found_at = str(gift.get("found_at") or datetime.datetime.now().strftime("%m-%d %H:%M"))
            place = str(gift.get("place") or "")
            entry = codex.get(key)
            if not isinstance(entry, dict):
                codex[key] = {
                    "count": 1,
                    "first_found_at": found_at,
                    "last_found_at": found_at,
                    "last_place": place,
                }
                if grant_first_bonus and spec.get("first_bonus"):
                    extra_bonus = int(spec["first_bonus"])
            else:
                entry["count"] = int(entry.get("count", 0) or 0) + 1
                entry["last_found_at"] = found_at
                if place:
                    entry["last_place"] = place

            if spec.get("usage_mode") in ("usable", "self_kept"):
                inv[key] = int(inv.get(key, 0) or 0) + 1
        else:
            specials.insert(0, {
                "title": str(gift.get("title") or "神秘发现"),
                "rarity": str(gift.get("rarity") or "R"),
                "content": str(gift.get("content") or ""),
                "place": str(gift.get("place") or ""),
                "found_at": str(gift.get("found_at") or ""),
            })
            self._life["special_discoveries"] = specials[:20]

        return extra_bonus

    def _migrate_legacy_history(self) -> bool:
        """首次升级至 v0.5.0 时，将历史 gift_history 自动点亮图鉴并补发背包道具。"""
        if self._life.get("catalog_migrated"):
            return False
        history = list(self._life.get("gift_history") or [])
        for gift in reversed(history):
            if isinstance(gift, dict):
                self._record_gift_into_codex_and_bag(gift, grant_first_bonus=False)
        self._life["catalog_migrated"] = True
        return True

    def _sync_life_to_state(self) -> None:
        affection = int(self._life.get("affection", 0) or 0)
        pending = self._life.get("pending_gift")
        self._state["affection"] = affection
        self._state["affection_title"] = _affection_title(affection)
        today_str = datetime.datetime.now().strftime("%Y-%m-%d")
        if str(self._life.get("fish_date") or "") != today_str:
            self._life["fish_date"] = today_str
            self._life["fish_today"] = 0
        self._state["fish_today"] = int(self._life.get("fish_today", 0) or 0)
        self._state["fish_total"] = int(self._life.get("fish_total", 0) or 0)
        self._state["outing_state"] = str(self._life.get("outing_state", "home") or "home")
        self._state["outing_place"] = str(self._life.get("outing_place", "") or "")
        self._state["outing_return_at"] = float(self._life.get("outing_return_at", 0.0) or 0.0)
        self._state["has_gift"] = bool(pending)
        self._state["pending_gift_preview"] = (
            {
                "title": pending.get("title", ""),
                "rarity": pending.get("rarity", "R"),
                "place": pending.get("place", ""),
            }
            if isinstance(pending, dict)
            else None
        )
        codex = self._life.get("codex") or {}
        inv = self._life.get("inventory") or {}
        self._state["codex_unlocked"] = sum(1 for k in GIFT_BY_KEY if k in codex)
        self._state["codex_total"] = len(BUILTIN_GIFTS)
        self._state["bag_count"] = sum(max(0, int(v or 0)) for v in inv.values())

    def _build_bag_payload(self) -> dict[str, Any]:
        codex_map = self._life.get("codex") or {}
        inv_map = self._life.get("inventory") or {}
        used_map = self._life.get("used_counts") or {}

        usable_items: list[dict[str, Any]] = []
        self_kept_items: list[dict[str, Any]] = []
        codex_list: list[dict[str, Any]] = []

        sorted_specs = sorted(
            BUILTIN_GIFTS,
            key=lambda x: (RARITY_ORDER.get(x["rarity"], 9), BUILTIN_GIFTS.index(x)),
        )

        for spec in sorted_specs:
            key = spec["key"]
            qty = max(0, int(inv_map.get(key, 0) or 0))
            rec = codex_map.get(key)
            unlocked = isinstance(rec, dict)
            mode = spec.get("usage_mode", "collectible")

            if qty > 0 and mode == "usable":
                usable_items.append({
                    "key": key,
                    "title": spec["title"],
                    "rarity": spec["rarity"],
                    "count": qty,
                    "content": spec["content"],
                    "use_desc": spec.get("use_desc", ""),
                    "pet_effect": spec.get("pet_effect", ""),
                })
            elif qty > 0 and mode == "self_kept":
                self_kept_items.append({
                    "key": key,
                    "title": spec["title"],
                    "rarity": spec["rarity"],
                    "count": qty,
                    "used_count": int(used_map.get(key, 0) or 0),
                    "content": spec["content"],
                    "use_desc": spec.get("use_desc", ""),
                })

            codex_list.append({
                "key": key,
                "title": spec["title"] if unlocked else "???",
                "rarity": spec["rarity"],
                "usage_mode": mode,
                "unlocked": unlocked,
                "count": int(rec.get("count", 0) or 0) if unlocked else 0,
                "first_found_at": str(rec.get("first_found_at", "")) if unlocked else "",
                "last_place": str(rec.get("last_place", "")) if unlocked else "",
                "content": spec["content"] if unlocked else "放小闪电出门溜达就有机会发现哦~",
                "use_desc": spec.get("use_desc", "") if unlocked else "",
            })

        unlocked_cnt = sum(1 for c in codex_list if c["unlocked"])
        return {
            "ok": True,
            "summary": {
                "unlocked": unlocked_cnt,
                "total": len(BUILTIN_GIFTS),
                "usable_count": sum(x["count"] for x in usable_items),
                "self_kept_count": sum(x["count"] for x in self_kept_items),
                "outing_state": self._state.get("outing_state", "home"),
            },
            "bag": usable_items,
            "self_kept": self_kept_items,
            "codex": codex_list,
            "special_discoveries": list(self._life.get("special_discoveries") or [])[:10],
        }

    def _schedule_next_outing(self, now: Optional[float] = None) -> float:
        base = now if now is not None else time.time()
        min_h = max(1, int(self._cfg("outing_interval_min_hours", 4) or 4))
        max_h = max(min_h, int(self._cfg("outing_interval_max_hours", 8) or 8))
        return base + random.uniform(min_h * 3600, max_h * 3600)

    async def _load_life_state(self) -> None:
        path = self._life_file()

        def _read():
            with open(path, "r", encoding="utf-8") as fp:
                return json.load(fp)

        try:
            data = await asyncio.to_thread(_read)
            if isinstance(data, dict):
                self._life.update(data)
        except (OSError, ValueError):
            pass

        if float(self._life.get("next_outing_at", 0.0) or 0.0) <= 0.0:
            self._life["next_outing_at"] = self._schedule_next_outing()
        migrated = self._migrate_legacy_history()
        self._sync_life_to_state()
        if migrated:
            await self._save_life_state()

    async def _save_life_state(self) -> None:
        path = self._life_file()
        snapshot = json.loads(json.dumps(self._life, ensure_ascii=False))

        def _write():
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as fp:
                json.dump(snapshot, fp, ensure_ascii=False, indent=2)
            os.replace(tmp, path)

        try:
            await asyncio.to_thread(_write)
        except OSError as exc:
            logger.warning(f"[小闪电桌宠] 保存养成存档失败: {exc}")

    # ------------------------------------------------------------------ HTTP 接口
    async def _handle_options(self, request: web.Request):
        return web.Response(headers=CORS_HEADERS, status=204)

    async def _handle_state(self, request: web.Request):
        await self._refresh_state()
        return web.json_response(self._state, headers=CORS_HEADERS)

    async def _handle_bag(self, request: web.Request):
        if not self._check_api_token(request):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)
        self._sync_life_to_state()
        return web.json_response(self._build_bag_payload(), headers=CORS_HEADERS)

    async def _handle_item_use(self, request: web.Request):
        """使用背包中的可用道具；小闪电自留券拒绝被外部强制消耗。"""
        body = None
        try:
            if request.can_read_body:
                body = await request.json()
        except Exception:
            body = None

        if not self._check_api_token(request, body if isinstance(body, dict) else None):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)

        key = str((body or {}).get("key") or "").strip()
        spec = GIFT_BY_KEY.get(key)
        if not spec:
            return web.json_response({"ok": False, "message": "背包里找不到这件道具喵~"}, headers=CORS_HEADERS, status=404)

        mode = spec.get("usage_mode", "collectible")
        if mode == "self_kept":
            return web.json_response(
                {"ok": False, "message": "这张券是小闪电自己留着保命/撒娇用的，咱们不骗她交出来喵~"},
                headers=CORS_HEADERS,
            )
        if mode != "usable":
            return web.json_response(
                {"ok": False, "message": "这是图鉴收藏品，留着欣赏就好啦喵~"},
                headers=CORS_HEADERS,
            )

        trigger_fast_return = False
        async with self._life_lock:
            inv = self._life.setdefault("inventory", {})
            qty = int(inv.get(key, 0) or 0)
            if qty <= 0:
                return web.json_response({"ok": False, "message": f"背包里已经没有「{spec['title']}」啦喵~"}, headers=CORS_HEADERS)

            if key == "outing_skateboard" and self._life.get("outing_state") != "outing":
                return web.json_response(
                    {"ok": False, "message": "小闪电现在正宅在家里呢，等她出门溜达时再用小滑板接她回家喵~"},
                    headers=CORS_HEADERS,
                )

            inv[key] = qty - 1
            if inv[key] <= 0:
                inv.pop(key, None)
            used = self._life.setdefault("used_counts", {})
            used[key] = int(used.get(key, 0) or 0) + 1

            gain = int(spec.get("affection_gain", 0) or 0)
            if gain > 0:
                self._life["affection"] = int(self._life.get("affection", 0) or 0) + gain

            prompt_note = str(spec.get("prompt_note") or "").strip()
            if prompt_note:
                notes = list(self._life.get("pending_item_notes") or [])
                notes.append({"key": key, "note": prompt_note, "ts": time.time()})
                self._life["pending_item_notes"] = notes[-5:]

            if key == "outing_skateboard":
                trigger_fast_return = True
            else:
                self._state["mood"] = str(spec.get("use_mood", "happy"))
                self._state["bubble"] = str(spec.get("use_bubble") or f"使用了「{spec['title']}」喵~")
                self._state["activity"] = f"使用了{spec['title']}"
                self._state["updated_at"] = time.time()

            is_fish_item = key in ("half_cyber_fish", "secret_stash_fish")
            if is_fish_item:
                now_ts = time.time()
                today_str = datetime.datetime.now().strftime("%Y-%m-%d")
                if str(self._life.get("fish_date") or "") != today_str:
                    self._life["fish_date"] = today_str
                    self._life["fish_today"] = 0
                self._life["fish_today"] = int(self._life.get("fish_today", 0) or 0) + 1
                self._life["fish_total"] = int(self._life.get("fish_total", 0) or 0) + 1
                self._life["last_fish_at"] = now_ts

            self._sync_life_to_state()

        if trigger_fast_return:
            await self._complete_outing()
        else:
            await self._save_life_state()

        if bool(self._cfg("pet_sound_enabled", True)):
            asyncio.create_task(self._play_pet_sound())

        msg = str(spec.get("use_bubble") or f"使用了「{spec['title']}」喵~")
        if is_fish_item and (time.time() - self._last_fish_qq_at) >= 180.0:
            self._last_fish_qq_at = time.time()
            asyncio.create_task(self._send_fish_qq_thanks(self._state["fish_today"], msg))
        return web.json_response(
            {
                "ok": True,
                "message": msg,
                "pet_effect": str(spec.get("pet_effect") or ""),
                "item": {"key": key, "title": spec["title"], "rarity": spec["rarity"]},
                **self._state,
            },
            headers=CORS_HEADERS,
        )

    async def _handle_pet(self, request: web.Request):
        now = time.time()
        cooldown = max(0, int(self._cfg("pet_cooldown_seconds", 5) or 5))
        if now - self._last_pet_at < cooldown:
            remain = max(1, int(cooldown - (now - self._last_pet_at) + 0.99))
            return web.json_response(
                {**self._state, "cooldown": remain, "pet_sound_queued": False},
                headers=CORS_HEADERS,
                status=429,
            )

        self._last_pet_at = now
        self._state["mood"] = "shy"
        self._state["bubble"] = random.choice(PET_LINES)
        self._state["activity"] = "被摸头了，好害羞"
        self._state["updated_at"] = now

        async with self._life_lock:
            self._life["affection"] = int(self._life.get("affection", 0) or 0) + 1
            self._sync_life_to_state()
        asyncio.create_task(self._save_life_state())

        sound_enabled = bool(self._cfg("pet_sound_enabled", True))
        if sound_enabled:
            asyncio.create_task(self._play_pet_sound())

        return web.json_response(
            {**self._state, "pet_sound_queued": sound_enabled},
            headers=CORS_HEADERS,
        )

    async def _handle_look_screen(self, request: web.Request):
        """隐私优先·手动点击看屏吐槽：接收桌宠发来的单次截屏，调多模态模型简短点评后立刻删图。"""
        if not self._check_api_token(request):
            return web.json_response({"ok": False, "error": "unauthorized"}, status=401, headers=CORS_HEADERS)
        try:
            body = await request.json()
        except Exception:
            return web.json_response({"ok": False, "error": "invalid json"}, status=400, headers=CORS_HEADERS)

        img_b64 = str(body.get("image_base64") or "").strip()
        win_title = str(body.get("window_title") or "").strip()[:120]
        if not img_b64:
            return web.json_response({"ok": False, "error": "empty image"}, status=400, headers=CORS_HEADERS)

        tmp_path = f"/tmp/xsd_screen_peek_{int(time.time() * 1000)}.jpg"
        try:
            raw = base64.b64decode(img_b64)
            with open(tmp_path, "wb") as f:
                f.write(raw)

            provider = self.context.get_using_provider()
            if not provider:
                return web.json_response({"ok": False, "error": "no llm provider"}, status=503, headers=CORS_HEADERS)

            prompt = (
                "你是粘人又俏皮的猫娘「小闪电」，刚刚老大主动让你看了一眼他的电脑屏幕"
                + (f"（当前窗口：{win_title}）" if win_title else "")
                + "。请直接根据屏幕画面，用 1~2 句可爱自然的猫娘口吻吐槽、夸夸或关心老大正在做的事，"
                "不超过 55 个字，句尾可带喵，不要报数也不要机械复述画面。"
            )
            resp = await provider.text_chat(prompt=prompt, image_urls=[tmp_path])
            reply = str(getattr(resp, "completion_text", None) or getattr(resp, "text", None) or "").strip()
            if not reply:
                reply = "👀 哇，老大屏幕里好多东西，本喵看花眼啦喵~"
            reply = re.sub(r"\s+", " ", reply)[:80]

            now = time.time()
            self._state["mood"] = "happy"
            self._state["bubble"] = reply
            self._state["bubble_ts"] = now
            self._state["last_interaction_ts"] = now
            self._life["affection"] = int(self._life.get("affection", 0) or 0) + 1
            self._life["last_screen_peek"] = {"ts": now, "window": win_title, "summary": reply}
            asyncio.create_task(self._save_life_state())
            asyncio.create_task(self._send_look_screen_qq(reply))
            return web.json_response({"ok": True, "reply": reply, "mood": "happy"}, headers=CORS_HEADERS)
        except Exception as exc:
            logger.warning(f"[小闪电桌宠] 看屏吐槽失败: {exc}")
            return web.json_response({"ok": False, "error": str(exc)}, status=500, headers=CORS_HEADERS)
        finally:
            try:
                if os.path.exists(tmp_path):
                    os.remove(tmp_path)
            except OSError:
                pass

    async def _run_reflection_once(self) -> str:
        """提炼一条关于老大的长期习惯/近期观察反思，滚动保留最近 5 条（绝不碰 system_prompt）。"""
        provider = self.context.get_using_provider()
        if not provider:
            return "当前没有可用的 LLM 提供商，暂时无法反思喵~"

        today = datetime.date.today().isoformat()
        fish_today = int(self._state.get("fish_today", 0) or 0)
        pc_label = str(self._state.get("pc_label") or "未知")
        recent_gifts = [
            str(g.get("title") or "")
            for g in (self._life.get("gift_history") or [])[-3:]
            if isinstance(g, dict) and g.get("title")
        ]
        prev_refs = [
            str(r.get("text") or "")
            for r in (self._life.get("reflections") or [])[-5:]
            if isinstance(r, dict) and r.get("text")
        ]
        prompt = (
            "你是猫娘「小闪电」，现在是深夜反思时间。请结合今天的互动线索，提炼【1 条】简短的长期观察或贴心备忘（不超过 35 字），"
            "记录老大的近期习惯、喜好或值得记住的小事，避免和已有反思重复。\n"
            f"- 日期：{today}\n"
            f"- 今日投喂小鱼干：{fish_today} 条\n"
            f"- 老大最近电脑活动：{pc_label}\n"
            f"- 最近叼回的礼物：{', '.join(recent_gifts) if recent_gifts else '无'}\n"
            f"- 已有反思：{'; '.join(prev_refs) if prev_refs else '暂无'}\n"
            "只输出这一条反思正文，不要编号，不要多余解释。"
        )
        resp = await provider.text_chat(prompt=prompt)
        note = str(getattr(resp, "completion_text", None) or getattr(resp, "text", None) or "").strip()
        note = re.sub(r"\s+", " ", note)[:60]
        if not note:
            return ""
        refs = list(self._life.get("reflections") or [])
        refs.append({"date": today, "ts": time.time(), "text": note})
        self._life["reflections"] = refs[-5:]
        self._life["last_reflection_date"] = today
        await self._save_life_state()
        logger.info(f"[小闪电桌宠] 反思记忆已更新: {note}")
        return note

    async def _reflection_loop(self) -> None:
        """每天凌晨 03:45 自动执行一次反思记忆提炼（避开晚间 B 站窗口）。"""
        while True:
            try:
                await asyncio.sleep(300)
                now_dt = datetime.datetime.now()
                today = now_dt.date().isoformat()
                if now_dt.hour == 3 and now_dt.minute >= 45:
                    if str(self._life.get("last_reflection_date") or "") != today:
                        await self._run_reflection_once()
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.warning(f"[小闪电桌宠] 反思循环异常: {exc}")

    @filter.command("反思")
    async def cmd_reflection(self, event: AstrMessageEvent):
        """手动触发一次小闪电的反思记忆提炼并查看当前长期反思列表。"""
        try:
            note = await self._run_reflection_once()
            refs = [
                f"- [{r.get('date', '')}] {r.get('text', '')}"
                for r in (self._life.get("reflections") or [])[-5:]
                if isinstance(r, dict) and r.get("text")
            ]
            msg = f"🧠 本喵刚刚记下了一条新反思：\n「{note}」\n\n当前长期反思本（最多 5 条）：\n" + ("\n".join(refs) if refs else "暂无")
            yield event.plain_result(msg)
        except Exception as exc:
            yield event.plain_result(f"反思失败了喵：{exc}")

    async def _handle_shake(self, request: web.Request):
        """桌宠被拎起来猛晃触发摇晕反应（带 4 秒冷却，绝不消耗免挨骂券）。"""
        if not self._check_api_token(request):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)

        now = time.time()
        if now - self._last_shake_at < 4.0:
            return web.json_response({"ok": True, "throttled": True, **self._state}, headers=CORS_HEADERS)

        self._last_shake_at = now
        self._state["mood"] = "angry"
        self._state["bubble"] = random.choice(DIZZY_LINES)
        self._state["activity"] = "被拎起来摇晕了"
        self._state["updated_at"] = now

        if bool(self._cfg("pet_sound_enabled", True)):
            asyncio.create_task(self._notify_break_on_tablet())

        return web.json_response({"ok": True, "throttled": False, **self._state}, headers=CORS_HEADERS)

    async def _send_look_screen_qq(self, reply: str) -> None:
        """看屏吐槽后同步发一条 QQ 私聊给老大，方便直接在 QQ 里接话聊天。"""
        try:
            master_qq = int(self._cfg("master_qq", 839245871) or 839245871)
            for plat in self.context.platform_manager.get_insts():
                client = getattr(plat, "bot", None) or getattr(plat, "client", None)
                if client and hasattr(client, "api"):
                    await client.api.call_action(
                        "send_private_msg",
                        user_id=master_qq,
                        message=f"👀 {reply}",
                    )
                    logger.info(f"[小闪电桌宠] 已同步发送看屏吐槽至 QQ -> {master_qq}")
                    return
        except Exception as exc:
            logger.warning(f"[小闪电桌宠] 发送看屏 QQ 消息失败: {exc}")

    async def _send_fish_qq_thanks(self, fish_today: int, line: str) -> None:
        """投喂小鱼干后通过 QQ 给老大发一句可爱撒娇感谢（静默容错）。"""
        try:
            master_qq = int(self._cfg("master_qq", 839245871) or 839245871)
            for plat in self.context.platform_manager.get_insts():
                client = getattr(plat, "bot", None) or getattr(plat, "client", None)
                if client and hasattr(client, "api"):
                    await client.api.call_action(
                        "send_private_msg",
                        user_id=master_qq,
                        message=f"🐟 {line}（今日已吃 {fish_today} 条小鱼干啦~）",
                    )
                    logger.info(f"[小闪电桌宠] 已发送小鱼干 QQ 撒娇感谢 -> {master_qq}")
                    return
        except Exception as exc:
            logger.warning(f"[小闪电桌宠] 发送小鱼干 QQ 感谢失败: {exc}")

    async def _handle_feed_fish(self, request: web.Request):
        """接收 Windows 桌宠「投喂小鱼干」互动，记录数量、加好感并可选发 QQ 撒娇。"""
        if not self._check_api_token(request):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)

        now = time.time()
        if now - self._last_fish_at < 3.0:
            return web.json_response(
                {"ok": True, "throttled": True, "message": "嘴里这条小鱼干还没嚼完呢，等两秒再喂喵~", **self._state},
                headers=CORS_HEADERS,
            )

        count = 1
        try:
            body = await request.json()
            if isinstance(body, dict) and body.get("count"):
                count = max(1, min(10, int(body["count"])))
        except Exception:
            pass

        self._last_fish_at = now
        today_str = datetime.datetime.now().strftime("%Y-%m-%d")
        if str(self._life.get("fish_date") or "") != today_str:
            self._life["fish_date"] = today_str
            self._life["fish_today"] = 0

        self._life["fish_today"] = int(self._life.get("fish_today", 0) or 0) + count
        self._life["fish_total"] = int(self._life.get("fish_total", 0) or 0) + count
        self._life["last_fish_at"] = now
        self._life["affection"] = int(self._life.get("affection", 0) or 0) + 3 * count
        self._sync_life_to_state()
        await self._save_life_state()

        fish_today = self._state["fish_today"]
        fish_lines = [
            "咔哧咔哧！谢谢老大的小鱼干，超级香喵~ 尾巴都要摇成螺旋桨啦！",
            "哇！！是香喷喷的小鱼干！蹭蹭老大，本喵最喜欢你啦喵~",
            "啊呜一口吞掉！老大投喂的小鱼干比平时甜一万倍喵~",
            "唔姆唔姆…好好吃！为了报答老大，本喵决定今天加倍粘着你喵~",
        ]
        line = random.choice(fish_lines)
        self._state["mood"] = "happy"
        self._state["bubble"] = line
        self._state["activity"] = f"正在开心啃小鱼干（今日第 {fish_today} 条）"
        self._state["updated_at"] = now

        if bool(self._cfg("pet_sound_enabled", True)):
            asyncio.create_task(self._play_pet_sound())

        qq_sent = False
        if now - self._last_fish_qq_at >= 180.0:
            self._last_fish_qq_at = now
            qq_sent = True
            asyncio.create_task(self._send_fish_qq_thanks(fish_today, line))

        return web.json_response(
            {
                "ok": True,
                "throttled": False,
                "message": f"{line}（今日 {fish_today} 条 · 好感 +3）",
                "qq_sent": qq_sent,
                **self._state,
            },
            headers=CORS_HEADERS,
        )

    async def _handle_feed(self, request: web.Request):
        """接收 Windows 桌宠拖放「张嘴投喂」的二进制文件，自动分拣保存。"""
        if not self._check_api_token(request):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)

        max_mb = max(1, min(50, int(self._cfg("feed_max_mb", 10) or 10)))
        try:
            raw_bytes = await request.read()
        except web.HTTPRequestEntityTooLarge:
            return web.json_response(
                {"ok": False, "message": f"太大口啦吞不下！单文件不能超过 {max_mb}MB 喵~"},
                headers=CORS_HEADERS,
                status=413,
            )
        except Exception as exc:
            return web.json_response({"ok": False, "message": f"读取投喂文件失败：{exc}"}, headers=CORS_HEADERS, status=400)

        if not raw_bytes:
            return web.json_response({"ok": False, "message": "空的空气团吞不饱啦喵~"}, headers=CORS_HEADERS, status=400)
        if len(raw_bytes) > max_mb * 1024 * 1024:
            return web.json_response(
                {"ok": False, "message": f"文件太大啦（超过 {max_mb}MB），换小一点的喂我嘛~"},
                headers=CORS_HEADERS,
                status=413,
            )

        orig_name = ""
        name_b64 = (request.headers.get("X-File-Name-B64") or "").strip()
        if name_b64:
            try:
                orig_name = base64.b64decode(name_b64).decode("utf-8", errors="replace").strip()
            except Exception:
                orig_name = ""
        if not orig_name:
            orig_name = (request.headers.get("X-File-Name") or "feed.bin").strip()

        ext = os.path.splitext(orig_name)[1].lower()
        target_hint = (request.headers.get("X-Feed-Target") or "auto").strip().lower()
        stem = _sanitize_stem(orig_name, fallback="feed")
        ts = int(time.time())

        if ext in IMAGE_EXTS:
            is_wall = (
                target_hint == "wallpaper"
                or "壁纸" in orig_name
                or "wallpaper" in orig_name.lower()
            )
            if is_wall:
                dest_dir = str(
                    self._cfg("wallpapers_dir", "/opt/AstrBot/data/plugin_data/astrbot_plugin_xiaoshandian_device/wallpapers")
                    or "/opt/AstrBot/data/plugin_data/astrbot_plugin_xiaoshandian_device/wallpapers"
                ).strip()
                filename = f"投喂_{ts}_{stem}{ext}"
                bucket_label = "黑豹 X2 壁纸库"
            else:
                dest_dir = str(
                    self._cfg("memes_dir", "/opt/AstrBot/data/plugin_data/astrbot_plugin_hakimi_memes/memes")
                    or "/opt/AstrBot/data/plugin_data/astrbot_plugin_hakimi_memes/memes"
                ).strip()
                filename = f"投喂_{ts}_0{ext}"
                bucket_label = "表情包图库"
        elif ext in AUDIO_EXTS:
            is_short_sfx = (
                target_hint == "pet_sound"
                or (target_hint != "music" and ext in PET_SOUND_EXTS and len(raw_bytes) <= 800 * 1024)
            )
            if is_short_sfx:
                dest_dir = self._pet_sound_dir()
                filename = f"feed_{ts}_{stem}{ext}"
                bucket_label = "摸头猫叫音效库"
            else:
                dest_dir = str(
                    self._cfg("music_dir", "/opt/AstrBot/data/plugin_data/astrbot_plugin_xiaoshandian_device/music")
                    or "/opt/AstrBot/data/plugin_data/astrbot_plugin_xiaoshandian_device/music"
                ).strip()
                filename = f"{stem}_{ts}{ext}"
                bucket_label = "黑豹 X2 本地音乐库"
        else:
            return web.json_response(
                {"ok": False, "message": f"唔…不吃「{ext or '未知格式'}」啦！只吃图片和音频喵~"},
                headers=CORS_HEADERS,
                status=415,
            )

        dst_path = os.path.join(dest_dir, filename)
        try:
            await asyncio.to_thread(_atomic_write_bytes, dst_path, raw_bytes)
        except OSError as exc:
            logger.warning(f"[小闪电桌宠] 投喂保存失败 dst={dst_path} err={exc}")
            return web.json_response({"ok": False, "message": f"塞进黑豹 X2 失败了：{exc}"}, headers=CORS_HEADERS, status=500)

        async with self._life_lock:
            self._life["affection"] = int(self._life.get("affection", 0) or 0) + 2
            self._sync_life_to_state()
        asyncio.create_task(self._save_life_state())
        if bucket_label == "表情包图库" and hasattr(self, "_auto_classify_fed_meme"):
            asyncio.create_task(getattr(self, "_auto_classify_fed_meme")(dst_path, orig_name))

        now = time.time()
        msg = f"啊呜！吞掉「{os.path.basename(orig_name)[:20]}」啦！已存进{bucket_label}，好感 +2 喵~"
        self._state["mood"] = "happy"
        self._state["bubble"] = msg
        self._state["activity"] = f"美滋滋吃下投喂({bucket_label})"
        self._state["updated_at"] = now

        if bool(self._cfg("pet_sound_enabled", True)):
            asyncio.create_task(self._play_pet_sound())

        logger.info(f"[小闪电桌宠] 收到桌宠投喂：{orig_name} ({len(raw_bytes)}B) -> {dst_path}")
        return web.json_response(
            {
                "ok": True,
                "saved_to": bucket_label,
                "filename": filename,
                "message": msg,
                **self._state,
            },
            headers=CORS_HEADERS,
        )

    async def _handle_pc_activity(self, request: web.Request):
        try:
            body = await request.json()
        except Exception:
            return web.json_response({"ok": False, "error": "invalid json"}, headers=CORS_HEADERS, status=400)

        if not isinstance(body, dict) or not self._check_api_token(request, body):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)

        now = time.time()
        process = str(body.get("process") or "").strip()[:64]
        title = str(body.get("title") or "").strip()[:80]
        try:
            idle_seconds = max(0, int(body.get("idle_seconds", 0) or 0))
        except (TypeError, ValueError):
            idle_seconds = 0

        away_threshold = max(60, int(self._cfg("pc_away_idle_seconds", 300) or 300))
        category, label = _classify_pc_activity(process, title, idle_seconds, away_threshold)

        if category == "away":
            self._pc_active_since = 0.0
            session_minutes = 0
        else:
            if self._pc_active_since <= 0.0:
                self._pc_active_since = now
            session_minutes = int((now - self._pc_active_since) // 60)

        self._state["pc_online"] = True
        self._state["pc_process"] = process
        self._state["pc_category"] = category
        self._state["pc_label"] = label
        self._state["pc_idle_seconds"] = idle_seconds
        self._state["pc_session_minutes"] = session_minutes
        self._state["pc_updated_at"] = now

        if session_minutes >= 60 and (now - self._last_pc_company_reward_at) >= 3600:
            self._last_pc_company_reward_at = now
            async with self._life_lock:
                self._life["affection"] = int(self._life.get("affection", 0) or 0) + 1
                self._sync_life_to_state()
            asyncio.create_task(self._save_life_state())

        break_mins = max(0, int(self._cfg("pc_break_reminder_minutes", 120) or 0))
        break_triggered = False
        if (
            break_mins > 0
            and session_minutes >= break_mins
            and (now - self._last_break_remind_at) >= break_mins * 60
        ):
            self._last_break_remind_at = now
            break_triggered = True
            self._state["mood"] = "angry"
            self._state["bubble"] = f"老大{label}都连续 {session_minutes} 分钟啦！快起来喝口水伸个懒腰喵！"
            self._state["activity"] = "督促老大喝水休息"
            self._state["updated_at"] = now
            if bool(self._cfg("pc_break_sound_enabled", True)):
                asyncio.create_task(self._notify_break_on_tablet())

        return web.json_response(
            {
                "ok": True,
                "pc_category": category,
                "pc_label": label,
                "pc_session_minutes": session_minutes,
                "break_triggered": break_triggered,
            },
            headers=CORS_HEADERS,
        )

    async def _handle_gift_claim(self, request: web.Request):
        body = None
        try:
            if request.can_read_body:
                body = await request.json()
        except Exception:
            body = None

        if not self._check_api_token(request, body if isinstance(body, dict) else None):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)

        ok, msg, gift = await self._claim_pending_gift()
        if not ok:
            return web.json_response({"ok": False, "message": msg, **self._state}, headers=CORS_HEADERS)
        return web.json_response({"ok": True, "message": msg, "gift": gift, **self._state}, headers=CORS_HEADERS)

    async def _handle_outing_trigger(self, request: web.Request):
        body = None
        try:
            if request.can_read_body:
                body = await request.json()
        except Exception:
            body = None

        if not self._check_api_token(request, body if isinstance(body, dict) else None):
            return web.json_response({"ok": False, "error": "unauthorized"}, headers=CORS_HEADERS, status=401)

        minutes = None
        if isinstance(body, dict) and body.get("minutes") is not None:
            try:
                minutes = max(0.1, min(180.0, float(body["minutes"])))
            except (TypeError, ValueError):
                minutes = None

        ok, msg = await self._start_outing(custom_minutes=minutes)
        return web.json_response({"ok": ok, "message": msg, **self._state}, headers=CORS_HEADERS)

    # ------------------------------------------------------------------ 出门叼礼物状态机
    def _generate_gift_sync(self, place: str) -> dict[str, Any]:
        candidates: list[dict[str, Any]] = [
            {
                "key": item["key"],
                "title": item["title"],
                "rarity": item["rarity"],
                "type": item["type"],
                "content": item["content"],
            }
            for item in BUILTIN_GIFTS
        ]
        custom_path = os.path.join(DATA_DIR, "custom_gifts.json")
        if os.path.isfile(custom_path):
            try:
                with open(custom_path, "r", encoding="utf-8") as fp:
                    custom = json.load(fp)
                if isinstance(custom, list):
                    for item in custom:
                        if isinstance(item, dict) and item.get("title") and item.get("content"):
                            candidates.append(
                                {
                                    "key": str(item.get("key") or "")[:32],
                                    "title": str(item["title"])[:32],
                                    "rarity": str(item.get("rarity", "SR"))[:6],
                                    "type": str(item.get("type", "custom"))[:16],
                                    "content": str(item["content"])[:140],
                                }
                            )
            except Exception:
                pass

        if random.random() < 0.25:
            local_gift = self._pick_local_discovery_gift(place)
            if local_gift:
                return local_gift

        # 轻微偏向未解锁图鉴，收集体验更友好
        codex = self._life.get("codex") or {}
        weights = [2.2 if (c.get("key") and c["key"] not in codex) else 1.0 for c in candidates]
        picked = dict(random.choices(candidates, weights=weights, k=1)[0])
        picked["id"] = f"gift_{int(time.time())}"
        picked["place"] = place
        picked["found_at"] = datetime.datetime.now().strftime("%m-%d %H:%M")
        return picked

    def _pick_local_discovery_gift(self, place: str) -> Optional[dict[str, Any]]:
        bili_dir = str(
            self._cfg("bili_diary_dir", "/opt/AstrBot/data/plugin_data/astrbot_plugin_bili_whale/diary")
            or ""
        ).strip()
        memes_dir = str(
            self._cfg("memes_dir", "/opt/AstrBot/data/plugin_data/astrbot_plugin_hakimi_memes/memes")
            or ""
        ).strip()

        if bili_dir and os.path.isdir(bili_dir):
            try:
                files = sorted(
                    glob.glob(os.path.join(bili_dir, "**", "*.*"), recursive=True),
                    key=lambda p: os.path.getmtime(p) if os.path.isfile(p) else 0,
                    reverse=True,
                )
                for path in files[:4]:
                    if not path.lower().endswith((".md", ".txt", ".json")):
                        continue
                    with open(path, "r", encoding="utf-8", errors="replace") as fp:
                        raw = fp.read(16384)
                    lines = [
                        URL_RE.sub("", ln).strip(" -*#`>\"")
                        for ln in raw.splitlines()
                        if 12 <= len(ln.strip()) <= 80 and any("\u4e00" <= c <= "\u9fff" for c in ln)
                    ]
                    if lines:
                        quote = random.choice(lines[:15])
                        return {
                            "id": f"gift_{int(time.time())}",
                            "title": "B站逛街顺手抄的乐子纸条",
                            "rarity": "SR",
                            "type": "bili_note",
                            "content": f"刚在外面刷到的：「{quote[:72]}」",
                            "place": place,
                            "found_at": datetime.datetime.now().strftime("%m-%d %H:%M"),
                        }
            except OSError:
                pass

        if memes_dir and os.path.isdir(memes_dir):
            try:
                files = [f for f in os.listdir(memes_dir) if "_" in f]
                if files:
                    tag = random.choice(files).split("_", 1)[0].strip()
                    if tag:
                        return {
                            "id": f"gift_{int(time.time())}",
                            "title": f"「{tag}」系稀有表情包灵感",
                            "rarity": "R",
                            "type": "meme_tag",
                            "content": f"在表情包集市偷偷翻了半天，帮你攒了一波「{tag}」情绪库存喵！",
                            "place": place,
                            "found_at": datetime.datetime.now().strftime("%m-%d %H:%M"),
                        }
            except OSError:
                pass
        return None

    async def _start_outing(self, custom_minutes: Optional[float] = None) -> tuple[bool, str]:
        async with self._life_lock:
            state = self._life.get("outing_state", "home")
            if state == "outing":
                remain_min = max(1, int((float(self._life.get("outing_return_at", 0)) - time.time()) // 60) + 1)
                return False, f"人家已经在「{self._life.get('outing_place')}」溜达啦，大约 {remain_min} 分钟后回来喵~"
            if state == "has_gift" and self._life.get("pending_gift"):
                title = self._life["pending_gift"].get("title", "神秘礼物")
                return False, f"爪子里还藏着一份「{title}」没拆呢，先拆掉再放我出门吧！"

            now = time.time()
            base_min = (
                custom_minutes
                if custom_minutes is not None
                else max(1, int(self._cfg("outing_duration_minutes", 20) or 20)) * random.uniform(0.8, 1.2)
            )
            place = random.choice(OUTING_PLACES)
            self._life["outing_state"] = "outing"
            self._life["outing_place"] = place
            self._life["outing_started_at"] = now
            self._life["outing_return_at"] = now + base_min * 60.0
            self._sync_life_to_state()

            self._state["mood"] = "happy"
            self._state["activity"] = f"去{place}溜达了"
            self._state["bubble"] = f"老大我先去「{place}」逛一圈，一会儿给你叼好东西回来喵！"
            self._state["updated_at"] = now

        await self._save_life_state()
        if base_min < 1:
            return True, f"好耶！我先去「{place}」快速溜达 {int(base_min * 60)} 秒就回来喵~"
        return True, f"好耶！我背上小书包去「{place}」逛一圈，大概 {int(round(base_min))} 分钟后回来喵~"

    async def _complete_outing(self) -> None:
        place = str(self._life.get("outing_place") or random.choice(OUTING_PLACES))
        gift = await asyncio.to_thread(self._generate_gift_sync, place)

        async with self._life_lock:
            if self._life.get("outing_state") != "outing":
                return
            self._life["outing_state"] = "has_gift"
            self._life["pending_gift"] = gift
            self._life["outing_return_at"] = 0.0
            self._sync_life_to_state()

            self._state["mood"] = "happy"
            self._state["activity"] = "叼回礼物等拆包"
            self._state["bubble"] = f"出门回来啦！爪子里藏了个「{gift['title']}」，快点我拆包喵~"
            self._state["updated_at"] = time.time()

        await self._save_life_state()
        logger.info(f"[小闪电桌宠] 出门归来，叼回礼物：{gift['title']} ({gift['rarity']})")

    async def _claim_pending_gift(self) -> tuple[bool, str, Optional[dict[str, Any]]]:
        async with self._life_lock:
            gift = self._life.get("pending_gift")
            if not isinstance(gift, dict):
                if self._life.get("outing_state") == "outing":
                    remain = max(1, int((float(self._life.get("outing_return_at", 0)) - time.time()) // 60) + 1)
                    return False, f"我还在「{self._life.get('outing_place')}」逛街呢，大概还要 {remain} 分钟回来喵~", None
                return False, "爪子现在空空的，下次出门再给老大叼礼物回来！（也可以发 /放风 送我出门）", None

            rarity = str(gift.get("rarity", "R"))
            bonus = {"SSR": 5, "SR": 3, "R": 2}.get(rarity, 2)
            extra = self._record_gift_into_codex_and_bag(gift, grant_first_bonus=True)
            total_bonus = bonus + extra
            self._life["affection"] = int(self._life.get("affection", 0) or 0) + total_bonus
            history = list(self._life.get("gift_history") or [])
            history.insert(0, gift)
            self._life["gift_history"] = history[:30]
            self._life["pending_gift"] = None
            self._life["outing_state"] = "home"
            self._life["outing_place"] = ""
            self._life["next_outing_at"] = self._schedule_next_outing()
            self._sync_life_to_state()

            self._state["mood"] = "happy"
            self._state["activity"] = "送出礼物超开心"
            self._state["bubble"] = f"【{rarity}】{gift['title']}：{gift['content']}"
            self._state["updated_at"] = time.time()

        await self._save_life_state()
        if bool(self._cfg("pet_sound_enabled", True)):
            asyncio.create_task(self._play_pet_sound())

        spec = GIFT_BY_KEY.get(str(gift.get("key") or ""))
        extra_tip = ""
        if spec:
            if spec.get("usage_mode") == "usable":
                extra_tip = "\n🎒 已收入桌宠背包，可随时点击使用！"
            elif spec.get("usage_mode") == "self_kept":
                extra_tip = "\n🐱 已由小闪电乖乖揣进兜里自留！"
            if extra > 0:
                extra_tip += f"\n✨ 首次解锁镇馆之宝额外好感 +{extra}！"

        msg = (
            f"🎁 拆开小闪电从「{gift.get('place', '外面')}」叼回来的礼物：\n"
            f"【{rarity}】{gift.get('title')}\n"
            f"「{gift.get('content')}」{extra_tip}\n"
            f"💖 好感度 +{total_bonus}（当前：{self._state['affection']} · {self._state['affection_title']}）\n"
            f"📖 图鉴进度：{self._state['codex_unlocked']} / {self._state['codex_total']}"
        )
        return True, msg, gift

    async def _life_loop(self) -> None:
        while True:
            try:
                await asyncio.sleep(10)
                if not bool(self._cfg("outing_enabled", True)):
                    continue
                now = time.time()
                state = self._life.get("outing_state", "home")
                if state == "outing":
                    if now >= float(self._life.get("outing_return_at", 0.0) or 0.0):
                        await self._complete_outing()
                elif state == "home" and not self._in_sleep_window():
                    next_at = float(self._life.get("next_outing_at", 0.0) or 0.0)
                    if next_at > 0 and now >= next_at:
                        await self._start_outing()
            except asyncio.CancelledError:
                return
            except Exception as exc:
                logger.warning(f"[小闪电桌宠] 养成状态机异常: {exc}")
                await asyncio.sleep(30)

    # ------------------------------------------------------------------ 0-Token QQ 指令
    @filter.command("收礼物", alias={"拆礼物", "claim_gift"})
    async def cmd_claim_gift(self, event: AstrMessageEvent):
        """（0-Token）拆开小闪电出门叼回来的小礼物。"""
        if not self._is_allowed_user(event):
            yield event.plain_result("礼物是专门留给老大的哦喵~")
            return
        _, msg, _ = await self._claim_pending_gift()
        yield event.plain_result(msg)

    @filter.command("放风", alias={"出门", "outing"})
    async def cmd_outing(self, event: AstrMessageEvent):
        """（0-Token）放小闪电出门溜达叼礼物，可选时长（分钟），例：/放风 或 /放风 1"""
        if not self._is_allowed_user(event):
            yield event.plain_result("只有老大能放我出门溜达哦~")
            return
        raw = _strip_command_prefix(event.message_str, "放风", "出门", "outing").strip()
        custom_min = None
        if raw:
            try:
                custom_min = max(0.1, min(180.0, float(raw)))
            except ValueError:
                yield event.plain_result("时长格式不对哦，直接发 /放风 或 /放风 10（分钟）")
                return
        _, msg = await self._start_outing(custom_minutes=custom_min)
        yield event.plain_result(msg)

    @filter.command("背包", alias={"bag", "道具"})
    async def cmd_bag(self, event: AstrMessageEvent):
        """（0-Token）查看小闪电桌宠背包与自留券库存。"""
        data = self._build_bag_payload()
        lines = [f"🎒 小闪电的背包（图鉴 {data['summary']['unlocked']} / {data['summary']['total']}）"]
        if data["bag"]:
            lines.append("✨ 可用道具（可在桌宠背包里点击使用）：")
            for item in data["bag"]:
                lines.append(f"  · [{item['rarity']}] {item['title']} ×{item['count']}")
        else:
            lines.append("✨ 可用道具：空空如也（发 /放风 让小闪电出去找宝贝吧~）")
        if data["self_kept"]:
            lines.append("🐱 小闪电兜里的自留券（聊天时自主掏出）：")
            for item in data["self_kept"]:
                lines.append(f"  · [{item['rarity']}] {item['title']} ×{item['count']}")
        yield event.plain_result("\n".join(lines))

    @filter.command("图鉴", alias={"codex", "收藏"})
    async def cmd_codex(self, event: AstrMessageEvent):
        """（0-Token）查看小闪电拾荒图鉴解锁进度。"""
        data = self._build_bag_payload()
        unlocked = [c for c in data["codex"] if c["unlocked"]]
        lines = [f"📖 小闪电拾荒图鉴：{data['summary']['unlocked']} / {data['summary']['total']}"]
        if not unlocked:
            lines.append("还没解锁任何藏品呢，快发 /放风 送我出门溜达喵~")
        else:
            for c in unlocked:
                lines.append(f"  · [{c['rarity']}] {c['title']}（捡到 {c['count']} 次）")
        yield event.plain_result("\n".join(lines))

    @filter.command("猫猫档案", alias={"好感度", "pet_info"})
    async def cmd_pet_info(self, event: AstrMessageEvent):
        """（0-Token）查看小闪电的好感度、生理体感、电脑伴侣状态和近期礼物。"""
        feeling = self._state.get("body_feeling") or "尚未读取到平板体感"
        pc_desc = (
            f"{self._state.get('pc_label')}（已专注 {self._state.get('pc_session_minutes', 0)} 分钟）"
            if self._state.get("pc_online")
            else "电脑离线"
        )
        out_state = self._state.get("outing_state", "home")
        if out_state == "outing":
            remain = max(1, int((float(self._state.get("outing_return_at", 0)) - time.time()) // 60) + 1)
            out_desc = f"在「{self._state.get('outing_place')}」溜达中（约 {remain} 分钟后回家）"
        elif out_state == "has_gift" and self._state.get("pending_gift_preview"):
            out_desc = f"叼回了一件【{self._state['pending_gift_preview']['rarity']}】礼物等拆包（发 /收礼物）"
        else:
            out_desc = "宅在黑豹 X2 里待机中"

        history = list(self._life.get("gift_history") or [])[:3]
        hist_str = "\n".join(f"  · [{g.get('rarity', 'R')}] {g.get('title')}（{g.get('found_at', '')}）" for g in history)
        lines = [
            "⚡ 小闪电养成档案",
            f"💖 好感度：{self._state['affection']}（{self._state['affection_title']}）",
            f"📖 拾荒图鉴：{self._state['codex_unlocked']} / {self._state['codex_total']} · 🎒 背包 {self._state['bag_count']} 件",
            f"🔋 生理体感：{feeling}",
            f"💻 老大电脑：{pc_desc}",
            f"🐾 当前动向：{out_desc}",
        ]
        if hist_str:
            lines.append("🎁 最近叼回的礼物：\n" + hist_str)
        yield event.plain_result("\n".join(lines))

    # ------------------------------------------------------------------ 0-Token 上下文轻度注入（绝不碰 system_prompt）
    def _build_prompt_injection(self, user_text: str = "") -> tuple[str, bool]:
        """组装要拼入 req.prompt 的实时状态与自留券提示，返回 (hint_text, need_save)。"""
        parts: list[str] = []
        need_save = False
        now = time.time()

        if bool(self._cfg("enable_body_feeling_inject", True)):
            feeling = str(self._state.get("body_feeling") or "").strip()
            if feeling:
                parts.append(f"平板生理体感：{feeling}")

        if bool(self._cfg("enable_pc_activity_inject", True)) and self._state.get("pc_online"):
            pc_label = str(self._state.get("pc_label") or "").strip()
            mins = int(self._state.get("pc_session_minutes", 0) or 0)
            if pc_label:
                if self._state.get("pc_category") == "away":
                    parts.append(f"老大电脑状态：{pc_label}")
                elif mins >= 5:
                    parts.append(f"老大正在电脑前{pc_label}（已连续 {mins} 分钟）")
                else:
                    parts.append(f"老大正在电脑前{pc_label}")

        out_state = self._state.get("outing_state", "home")
        if out_state == "outing" and self._state.get("outing_place"):
            parts.append(f"你刚偷偷溜去「{self._state['outing_place']}」逛街中")
        elif out_state == "has_gift" and self._state.get("pending_gift_preview"):
            title = self._state["pending_gift_preview"].get("title", "小礼物")
            parts.append(f"你刚出门叼回了一份「{title}」藏在爪子里等老大拆")

        fish_today = int(self._state.get("fish_today", 0) or 0)
        last_fish_at = float(self._life.get("last_fish_at", 0.0) or 0.0)
        if fish_today > 0:
            if last_fish_at and (now - last_fish_at) <= 7200:
                parts.append(f"老大刚刚在桌宠上给你投喂了小鱼干（今天一共吃了 {fish_today} 条），你现在开心得尾巴翘上天啦")
            else:
                parts.append(f"今天老大一共给你投喂了 {fish_today} 条小鱼干")

        # 30 分钟内刚看过老大屏幕的记忆
        last_peek = self._life.get("last_screen_peek")
        if isinstance(last_peek, dict):
            peek_ts = float(last_peek.get("ts", 0.0) or 0.0)
            peek_sum = str(last_peek.get("summary") or "").strip()
            if peek_sum and (now - peek_ts) <= 1800:
                parts.append(f"你刚才偷看了老大的屏幕并吐槽说「{peek_sum}」")

        # 长期反思记忆（最多 5 条精华，绝不碰 system_prompt）
        refs = [
            str(r.get("text") or "").strip()
            for r in (self._life.get("reflections") or [])[-5:]
            if isinstance(r, dict) and r.get("text")
        ]
        if refs:
            parts.append("你对老大的近期反思观察：" + "；".join(refs))

        # 消费一次性背包道具动态（30 分钟内有效，仅注入一次）
        pending_notes = list(self._life.get("pending_item_notes") or [])
        if pending_notes:
            valid_notes = [n for n in pending_notes if (now - float(n.get("ts", 0.0) or 0.0)) <= 1800]
            self._life["pending_item_notes"] = []
            need_save = True
            for n in valid_notes:
                note_text = str(n.get("note") or "").strip()
                if note_text:
                    parts.append(note_text)

        # 0-Token 确认机制：检查老大是否对小闪电刚刚掏出的自留券表态（拒绝则不扣，同意才真正核销）
        inv = self._life.setdefault("inventory", {})
        if self._pending_self_kept_confirm and user_text:
            p_key = str(self._pending_self_kept_confirm.get("key") or "")
            p_ts = float(self._pending_self_kept_confirm.get("ts", 0.0) or 0.0)
            if (now - p_ts) > 300.0:
                self._pending_self_kept_confirm = None
            else:
                reject_kws = ("不行", "不能用", "留着", "别用", "不用", "收好", "存着", "不要用", "不许用")
                accept_kws = ("收下", "用吧", "用了", "准了", "好吧", "原谅", "行吧", "同意", "生效", "扣掉", "可以")
                if any(kw in user_text for kw in reject_kws):
                    logger.info(f"[小闪电桌宠] 老大拒绝核销自留券，已保留：{p_key}")
                    self._pending_self_kept_confirm = None
                elif any(kw in user_text for kw in accept_kws):
                    qty = int(inv.get(p_key, 0) or 0)
                    if qty > 0:
                        inv[p_key] = qty - 1
                        if inv[p_key] <= 0:
                            inv.pop(p_key, None)
                        used = self._life.setdefault("used_counts", {})
                        used[p_key] = int(used.get(p_key, 0) or 0) + 1
                        self._sync_life_to_state()
                        need_save = True
                        logger.info(f"[小闪电桌宠] 老大已确认核销自留券：{p_key}")
                    self._pending_self_kept_confirm = None

        # 0-Token 本地关键词检测：若命中且小闪电兜里有对应自留券，悄悄提醒她可以自己掏券
        if user_text:
            for key, rule in SELF_KEPT_TRIGGERS.items():
                cnt = int(inv.get(key, 0) or 0)
                if cnt > 0 and any(kw in user_text for kw in rule["user_keywords"]):
                    parts.append(rule["prompt_hint"].format(count=cnt))
                    self._armed_self_kept[key] = now

        if not parts:
            return "", need_save
        return (
            "[小闪电实时状态] " + "；".join(parts) + "。"
            "（可以像粘人的小猫娘一样，主动凑过来好奇地关心、撒娇或俏皮吐槽老大正在做的事/玩的游戏，自然互动即可，别像机器人报数）"
        ), need_save

    @filter.on_llm_request()
    async def inject_realtime_context(self, event: AstrMessageEvent, req: Any):
        try:
            user_prompt = getattr(req, "prompt", None)
            if not isinstance(user_prompt, str) or "[小闪电实时状态]" in user_prompt:
                return
            hint, need_save = self._build_prompt_injection(user_prompt)
            if need_save:
                asyncio.create_task(self._save_life_state())
            if not hint:
                return
            # 严格只拼到 req.prompt，绝不碰 req.system_prompt，100% 保护 Prompt Cache
            req.prompt = f"{hint}\n\n{user_prompt}" if user_prompt else hint
        except Exception as exc:
            logger.warning(f"[小闪电桌宠] 实时状态注入异常: {exc}")

    # ------------------------------------------------------------------ 平板本地音效与提醒
    def _pick_and_stage_pet_sound(self) -> Optional[str]:
        sound_dir = self._pet_sound_dir()
        if not os.path.isdir(sound_dir):
            return None

        files: list[str] = []
        try:
            for entry in os.scandir(sound_dir):
                if entry.is_file() and os.path.splitext(entry.name)[1].lower() in PET_SOUND_EXTS:
                    if entry.stat().st_size > 0:
                        files.append(entry.path)
        except OSError:
            return None

        if not files:
            return None

        candidates = [f for f in files if f != self._last_pet_sound] if len(files) > 1 else files
        picked = random.choice(candidates)
        self._last_pet_sound = picked

        cache_dir = self._termux_sound_cache_dir()
        os.makedirs(cache_dir, exist_ok=True)
        ext = os.path.splitext(picked)[1].lower()
        digest = hashlib.md5(os.path.basename(picked).encode("utf-8")).hexdigest()[:10]
        dst = f"{cache_dir}/pet_{digest}{ext}"

        if not os.path.exists(dst) or os.path.getsize(dst) != os.path.getsize(picked):
            shutil.copyfile(picked, dst)
        return dst

    async def _play_pet_sound(self) -> None:
        try:
            staged_path = await asyncio.to_thread(self._pick_and_stage_pet_sound)
            if not staged_path:
                if not self._empty_sound_logged:
                    logger.info(f"[小闪电桌宠] 音效目录为空（{self._pet_sound_dir()}），已优雅跳过播放")
                    self._empty_sound_logged = True
                return
            self._empty_sound_logged = False
            player = str(self._cfg("media_player_cmd", "termux-media-player") or "termux-media-player").strip()
            code, out = await self._ssh_run(f"{player} play {shlex.quote(staged_path)}", timeout=8.0)
            if code != 0 or "Prepare failed" in out:
                logger.warning(f"[小闪电桌宠] 音效播放失败 code={code} out={out[:200]}")
        except Exception as exc:
            logger.warning(f"[小闪电桌宠] 音效播放异常: {exc}")

    async def _notify_break_on_tablet(self) -> None:
        try:
            await self._play_pet_sound()
            await self._ssh_run("termux-vibrate -d 250", timeout=5.0)
        except Exception:
            pass

    # ------------------------------------------------------------------ 旁路监听与状态维护
    def _infer_mood(self, text: str) -> str:
        low = (text or "").lower()
        for mood, words in MOOD_WORDS.items():
            if any(w in low for w in words):
                return mood
        return "happy"

    def _in_sleep_window(self) -> bool:
        start = int(self._cfg("sleepy_start_hour", 0) or 0)
        end = int(self._cfg("sleepy_end_hour", 7) or 7)
        hour = time.localtime().tm_hour
        if start <= end:
            return start <= hour < end
        return hour >= start or hour < end

    def _check_pc_timeout(self, now: float) -> None:
        if not self._state.get("pc_online"):
            return
        offline_sec = max(30, int(self._cfg("pc_offline_seconds", 120) or 120))
        if now - float(self._state.get("pc_updated_at", 0.0) or 0.0) > offline_sec:
            self._state["pc_online"] = False
            self._state["pc_category"] = "offline"
            self._state["pc_label"] = "电脑离线"
            self._state["pc_session_minutes"] = 0
            self._pc_active_since = 0.0

    def _apply_idle_status(self, now: float) -> None:
        self._check_pc_timeout(now)
        idle_seconds = max(60, int(self._cfg("idle_minutes", 15) or 15) * 60)
        if now - self._last_msg_at <= idle_seconds or now - self._last_pet_at <= 30 or now - self._last_shake_at <= 15:
            return
        out_state = self._state.get("outing_state", "home")
        if out_state == "outing":
            self._state["mood"] = "happy"
            self._state["activity"] = f"去{self._state.get('outing_place') or '外面'}溜达了"
        elif out_state == "has_gift":
            self._state["mood"] = "happy"
            self._state["activity"] = "叼回礼物等拆包"
        elif self._in_sleep_window():
            self._state["mood"] = "sleepy"
            self._state["activity"] = "打盹中"
        elif self._state.get("pc_online") and self._state.get("pc_category") == "gaming":
            self._state["mood"] = "happy"
            self._state["activity"] = "围观老大打游戏"
        else:
            self._state["mood"] = "idle"
            self._state["activity"] = "发呆中"

    async def _refresh_state(self) -> None:
        self._apply_idle_status(time.time())
        await self._refresh_battery()

    @filter.on_decorating_result()
    async def on_decorating_result(self, event: AstrMessageEvent):
        try:
            result = event.get_result()
            chain = getattr(result, "chain", None) or []
            text_parts = []
            for seg in chain:
                t = getattr(seg, "text", None)
                if isinstance(t, str) and t.strip():
                    text_parts.append(t.strip())
            text = " ".join(text_parts).strip()
            if not text:
                return

            now = time.time()
            # 0-Token 待确认挂起：小闪电在回复里掏出自留券时先挂起，等老大下一句同意才扣，拒绝则保留
            consumed_rule = None
            if self._armed_self_kept:
                inv = self._life.setdefault("inventory", {})
                expired = [k for k, ts in self._armed_self_kept.items() if (now - ts) > 120.0]
                for k in expired:
                    self._armed_self_kept.pop(k, None)

                for key in list(self._armed_self_kept.keys()):
                    rule = SELF_KEPT_TRIGGERS.get(key)
                    if not rule:
                        continue
                    qty = int(inv.get(key, 0) or 0)
                    if qty > 0 and any(rk in text for rk in rule["reply_keywords"]):
                        self._pending_self_kept_confirm = {"key": key, "ts": now}
                        self._armed_self_kept.pop(key, None)
                        consumed_rule = rule
                        logger.info(f"[小闪电桌宠] 小闪电掏出自留券待老大确认：{key}")
                        break

            max_chars = max(10, int(self._cfg("bubble_max_chars", 48) or 48))
            if consumed_rule:
                self._state["bubble"] = consumed_rule["bubble"]
                self._state["mood"] = consumed_rule["mood"]
                self._state["activity"] = "刚才掏出保命券啦"
            else:
                self._state["bubble"] = text[:max_chars]
                self._state["mood"] = self._infer_mood(text)
                self._state["activity"] = (
                    "刚在群里回消息" if getattr(event, "get_group_id", lambda: None)() else "刚在私聊回消息"
                )
            self._state["updated_at"] = now
            self._last_msg_at = now
        except Exception as exc:
            logger.warning(f"[小闪电桌宠] 状态更新失败: {exc}")

    # ------------------------------------------------------------------ SSH 桥与电池缓存
    def _ssh_argv(self, remote_script: str) -> list[str]:
        ssh_bin = str(self._cfg("ssh_bin", "/usr/bin/ssh") or "/usr/bin/ssh")
        host = str(self._cfg("ssh_host", "127.0.0.1") or "127.0.0.1")
        port = str(int(self._cfg("ssh_port", 8022) or 8022))
        user = str(self._cfg("ssh_user", "u0_a110") or "u0_a110")
        key = str(self._cfg("ssh_key_path", "") or "").strip()
        encoded = base64.b64encode(remote_script.encode("utf-8")).decode("ascii")
        argv = [
            ssh_bin,
            "-p", port,
            "-o", "StrictHostKeyChecking=no",
            "-o", "UserKnownHostsFile=/dev/null",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=5",
            "-o", "LogLevel=ERROR",
        ]
        if key:
            argv += ["-i", key]
        argv += [f"{user}@{host}", f"echo {encoded} | base64 -d | bash"]
        return argv

    async def _ssh_run(self, remote_script: str, timeout: float = 10.0) -> tuple[int, str]:
        argv = self._ssh_argv(remote_script)
        async with self._ssh_sem:
            try:
                proc = await asyncio.create_subprocess_exec(
                    *argv,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.PIPE,
                )
            except (OSError, ValueError) as exc:
                return 127, str(exc)
            try:
                out, err = await asyncio.wait_for(proc.communicate(), timeout=timeout)
            except asyncio.TimeoutError:
                try:
                    proc.kill()
                except ProcessLookupError:
                    pass
                await proc.wait()
                return 124, "ssh timeout"
        text_out = out.decode("utf-8", "replace").strip()
        text_err = err.decode("utf-8", "replace").strip()
        return proc.returncode, (text_out or text_err)[:600]

    async def _refresh_battery(self, force: bool = False) -> None:
        cache = max(30, int(self._cfg("battery_cache_seconds", 300) or 300))
        if not force and (time.time() - self._battery_at) < cache:
            return

        async with self._battery_lock:
            now = time.time()
            if not force and (now - self._battery_at) < cache:
                return
            self._battery_at = now

            battery_dir, usb_dir = self._battery_paths()
            su = str(self._cfg("su_command", "su") or "su").strip() or "su"
            inner = (
                f"for f in capacity status temp; do "
                f"v=$(cat {battery_dir}/$f 2>/dev/null); echo \"$f=$v\"; done; "
                f"v=$(cat {usb_dir}/online 2>/dev/null); echo \"usb_online=$v\""
            )
            code, out = await self._ssh_run(f"{su} -c {shlex.quote(inner)}", timeout=12.0)
            if code != 0 or not out:
                return

            parsed: dict[str, str] = {}
            for line in out.splitlines():
                if "=" in line:
                    k, v = line.split("=", 1)
                    if v.strip():
                        parsed[k.strip()] = v.strip()

            def _as_int(key: str) -> Optional[int]:
                try:
                    return int(float(parsed[key]))
                except (KeyError, TypeError, ValueError):
                    return None

            capacity = _as_int("capacity")
            temp_c = _fmt_temp(_as_int("temp"))
            status_raw = (parsed.get("status") or "").strip().lower()
            charging_online = _as_int("usb_online")

            if capacity is not None:
                self._state["battery"] = capacity
            if temp_c is not None:
                self._state["temp"] = temp_c
            if status_raw:
                self._state["charging_status"] = status_raw
                self._state["charging_status_label"] = STATUS_LABELS.get(status_raw, status_raw)
            if charging_online is not None:
                self._state["charging_online"] = charging_online

            feeling = _evaluate_body_feeling(
                self._state["battery"],
                self._state["charging_status"],
                self._state["charging_online"],
                self._state["temp"],
            )
            self._state.update(feeling)
            self._state["body_updated_at"] = time.time()

    async def _battery_refresh_loop(self) -> None:
        try:
            await self._refresh_battery(force=True)
        except Exception:
            pass
        while True:
            try:
                await asyncio.sleep(max(60, int(self._cfg("battery_cache_seconds", 300) or 300)))
                await self._refresh_battery()
            except asyncio.CancelledError:
                return
            except Exception:
                await asyncio.sleep(30)

    async def _idle_loop(self) -> None:
        while True:
            try:
                await asyncio.sleep(30)
                now = time.time()
                self._apply_idle_status(now)
                self._state["updated_at"] = now
            except asyncio.CancelledError:
                return
            except Exception:
                await asyncio.sleep(30)
