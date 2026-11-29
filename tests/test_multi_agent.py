"""
Kripto Multi-Agent Day Trader — Kapsamlı Birim ve Entegrasyon Testleri
11 Ajanın tamamını (Scanner, News, Whale, Entry, Exit, TimeMachine,
Budget, Risk, Broker, Alerts, Notifier) ve uçtan uca işlem döngüsünü test eder.
"""

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

PROJECT_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROJECT_DIR))

from agents.scanner_agent import analyze_symbol_setups
from agents.news_agent import check_symbol_news
from agents.entry_agent import check_entry
from agents.exit_agent import build_exit_plan
from agents.timemachine_agent import run_timemachine
from agents.budget_agent import size_position
from agents.risk_agent import check_order_risk
from agents.broker_agent import load_portfolio, reset_portfolio, execute_paper_buy
from agents.alerts_agent import monitor_open_positions


def make_synthetic_bars(n: int = 120, start_price: float = 100.0) -> list:
    """Testler için gerçekçi 5 dakikalık OHLCV mum dizisi üretir (son mum hacimli kırılım yapar)."""
    bars = []
    price = start_price
    # 00:00 UTC'den başlayan 5 dakikalık mumlar
    base_ts = 1710028800

    for i in range(n):
        if i < n - 1:
            # Sıkışma / konsolidasyon bölgesi (99.60 - 100.40 arası)
            wave = ((i % 6) - 2.5) * 0.08
            o = round(price, 4)
            c = round(100.0 + wave, 4)
            h = round(max(o, c) + 0.15, 4)
            l = round(min(o, c) - 0.15, 4)
            v = 1000.0 + (i % 5) * 80.0
            price = c
        else:
            # Son kapanmış mumda hacimli yukarı kırılım (20-bar zirvesi ve ORB üstü)
            o = round(price, 4)
            c = 101.10
            h = 101.25
            l = round(min(o, 99.95), 4)
            v = 4200.0
            price = c

        ts = base_ts + i * 300
        bars.append({
            "t": ts,
            "dt": f"2026-03-10 {(i // 12) % 24:02d}:{(i % 12) * 5:02d}",
            "o": o,
            "h": h,
            "l": l,
            "c": c,
            "v": v,
            "qv": round(v * c, 2),
            "tbv": round(v * 0.68, 2),
            "closed": True,
        })
    return bars


class TestMultiAgentSystem(unittest.TestCase):

    def setUp(self):
        with open(PROJECT_DIR / "config.json", "r", encoding="utf-8") as f:
            self.config = json.load(f)
        self.bars = make_synthetic_bars(120, start_price=100.0)

    def test_01_scanner_agent_detects_breakout(self):
        """Ajan 1 (Scanner): Kırılım mumlarında sinyal, kurulum ve OR seviyeleri üretmeli."""
        res = analyze_symbol_setups("SOLUSDT", self.bars, or_minutes=15)
        self.assertIsNotNone(res)
        self.assertEqual(res["symbol"], "SOLUSDT")
        self.assertGreater(res["score"], 0)
        self.assertTrue(len(res["setups"]) >= 1)
        self.assertGreater(res["or_high"], res["or_low"])

    def test_02_news_agent_veto_on_hack_headline(self):
        """Ajan 2 (News): Hack/Exploit haberlerinde işlemi otomatik VETO etmeli."""
        fake_news = [
            {
                "title": "Major exploit and hack reported on Solana bridge, funds drained",
                "summary": "Hackers drained funds in an exploit.",
                "source": "CoinDesk",
                "link": "https://example.com",
            }
        ]
        res = check_symbol_news("SOLUSDT", offline_headlines=fake_news, fetch_live=False)
        self.assertTrue(res["veto"])
        self.assertIn("hack_exploit", res["veto_reason"])

    def test_03_entry_agent_requires_closed_candle_breakout(self):
        """Ajan 4 (Entry): Tamamlanmış mum kırılım seviyesinin üzerindeyse triggered dönmeli."""
        hit = analyze_symbol_setups("SOLUSDT", self.bars, or_minutes=15)
        res = check_entry(
            symbol="SOLUSDT",
            setup=hit["primary_setup"],
            level=hit["level"],
            interval="5m",
            or_minutes=15,
            bars=self.bars,
        )
        self.assertEqual(res["status"], "triggered")
        self.assertGreater(res["price"], res["level"])

    def test_04_exit_agent_computes_2r_plan_and_breakeven(self):
        """Ajan 5 (Exit): Stop-Loss, 2R Take-Profit ve +1R Breakeven tetikleyicisini doğru hesaplamalı."""
        hit = analyze_symbol_setups("SOLUSDT", self.bars, or_minutes=15)
        entry_doc = check_entry(
            symbol="SOLUSDT",
            setup=hit["primary_setup"],
            level=hit["level"],
            interval="5m",
            or_minutes=15,
            bars=self.bars,
        )
        plan = build_exit_plan(entry_doc=entry_doc, config=self.config, stop_rule="auto")
        self.assertLess(plan["stop"], plan["entry"])
        self.assertGreater(plan["target"], plan["entry"])
        self.assertAlmostEqual(plan["reward_risk"], 2.0, places=1)
        self.assertAlmostEqual(
            plan["breakeven_trigger"] - plan["entry"],
            plan["entry"] - plan["stop"],
            places=4,
        )

    def test_05_timemachine_monte_carlo_simulation(self):
        """Ajan 6 (TimeMachine): Monte Carlo simülasyonu çalışmalı ve olasılık raporu üretmeli."""
        hit = analyze_symbol_setups("SOLUSDT", self.bars, or_minutes=15)
        entry_doc = check_entry(
            symbol="SOLUSDT",
            setup=hit["primary_setup"],
            level=hit["level"],
            interval="5m",
            or_minutes=15,
            bars=self.bars,
        )
        plan = build_exit_plan(entry_doc=entry_doc, config=self.config, stop_rule="auto")
        cfg = dict(self.config)
        cfg["timemachine"] = dict(self.config.get("timemachine", {}), sims=2000)
        tm = run_timemachine(plan=plan, config=cfg, bars=self.bars)
        self.assertIn("p_target", tm["mc"])
        self.assertIn("p_stop", tm["mc"])
        self.assertIn("avg_R", tm["mc"])

    def test_06_budget_agent_respects_500_budget_and_50_max_loss(self):
        """Ajan 7 (Budget): $500 kasa ve $50 maksimum zarar sınırını kesinlikle aşmamalı."""
        plan = {
            "symbol": "ETHUSDT",
            "setup": "orb",
            "entry": 2500.0,
            "stop": 2400.0,  # %4 stop mesafesi
            "target": 2700.0,
            "breakeven_trigger": 2600.0,
            "reward_to_risk": 2.0,
            "flat_by": "2099-01-01T00:00:00Z",
        }
        pf = {"cash": 500.0, "total_equity": 500.0, "positions": []}
        budget_doc = size_position(plan=plan, config=self.config, portfolio=pf, live_price=2500.0)
        self.assertIsNone(budget_doc["refusal"])
        self.assertLessEqual(budget_doc["max_loss_usd"], 50.01)
        self.assertLessEqual(budget_doc["notional_usd"], 500.0 * 0.75 + 0.01)
        self.assertLessEqual(budget_doc["notional_usd"], 500.0 * 0.90 + 0.01)
        self.assertGreater(budget_doc["qty"], 0)

    def test_07_risk_agent_16_rules_and_sha256_fingerprint(self):
        """Ajan 8 (Risk): 16 kuralı doğrulamalı ve 16 karakterlik SHA-256 parmak izi üretmeli."""
        plan = {
            "symbol": "BTCUSDT",
            "setup": "orb",
            "entry": 90000.0,
            "stop": 88500.0,
            "target": 93000.0,
            "breakeven_trigger": 91500.0,
            "reward_to_risk": 2.0,
            "flat_by": "2099-01-01T00:00:00Z",
        }
        pf = {"cash": 500.0, "total_equity": 500.0, "positions": [], "closed_trades": []}
        budget_doc = size_position(plan=plan, config=self.config, portfolio=pf, live_price=90000.0)
        order = budget_doc["orders"][0]

        risk_doc = check_order_risk(
            order=order,
            config=self.config,
            portfolio=pf,
            news_report={"veto": False},
            whale_report={"veto": False},
            timemachine_report={"approved": True},
        )
        self.assertEqual(risk_doc["verdict"], "PASS")
        self.assertEqual(len(risk_doc["fingerprint"]), 16)

    def test_08_broker_and_alerts_lifecycle_with_breakeven_and_tp(self):
        """Ajan 9 & 10 (Broker + Alerts): Pozisyon açma -> +1R Breakeven -> 2R Take-Profit tam döngüsü."""
        with tempfile.TemporaryDirectory() as tmpdir:
            pf_path = os.path.join(tmpdir, "portfolio.json")
            log_path = os.path.join(tmpdir, "broker_log.json")

            # 1. $500 Bakiye ile başlat
            pf = reset_portfolio(500.0, path=pf_path)
            self.assertEqual(pf["cash"], 500.0)

            plan = {
                "symbol": "SOLUSDT",
                "setup": "orb",
                "entry": 100.0,
                "stop": 95.0,
                "target": 110.0,
                "breakeven_trigger": 105.0,
                "reward_to_risk": 2.0,
                "flat_by": "2099-01-01T00:00:00Z",
            }
            budget_doc = size_position(plan=plan, config=self.config, portfolio=pf, live_price=100.0)
            order = budget_doc["orders"][0]
            risk_doc = check_order_risk(
                order=order,
                config=self.config,
                portfolio=pf,
                news_report={"veto": False},
                whale_report={"veto": False},
                timemachine_report={"approved": True},
            )

            # 2. Sanal Pozisyonu Aç
            exec_res = execute_paper_buy(
                order=order,
                risk_doc=risk_doc,
                config=self.config,
                timemachine_doc={"verdict": "ONAYLANDI"},
                portfolio_path=pf_path,
                log_path=log_path,
            )
            self.assertEqual(len(exec_res["portfolio"]["positions"]), 1)

            # 3. Fiyat $106'ya çıktı (+1R = $105 aşıldı) -> Breakeven tetiklenmeli!
            mon_1r = monitor_open_positions(
                config=self.config,
                portfolio_path=pf_path,
                log_path=log_path,
                live_prices_override={"SOLUSDT": 106.0},
            )
            self.assertEqual(len(mon_1r["breakeven_events"]), 1)
            pf_after_be = load_portfolio(self.config, path=pf_path)
            self.assertTrue(pf_after_be["positions"][0]["breakeven_moved"])
            self.assertGreater(pf_after_be["positions"][0]["stop_loss"], 100.0)

            # 4. Fiyat $111'e çıktı (TP = $110 aşıldı) -> Kar Al ile otomatik kapanmalı!
            mon_tp = monitor_open_positions(
                config=self.config,
                portfolio_path=pf_path,
                log_path=log_path,
                live_prices_override={"SOLUSDT": 111.0},
            )
            self.assertEqual(len(mon_tp["closed_events"]), 1)
            self.assertIn("TAKE_PROFIT", mon_tp["closed_events"][0]["exit_reason"])
            self.assertGreater(mon_tp["closed_events"][0]["pnl_usd"], 0)

            # 5. Kasa $500'ün üzerine çıkmış olmalı
            final_pf = load_portfolio(self.config, path=pf_path)
            self.assertEqual(len(final_pf["positions"]), 0)
            self.assertGreater(final_pf["total_equity"], 500.0)
            self.assertEqual(final_pf["stats"]["wins"], 1)



class TestLocalNotifierAndNoSecrets(unittest.TestCase):

    def test_09_notifier_writes_local_jsonl_and_strips_markup(self):
        from agents.notifier import LocalNotifier
        with tempfile.TemporaryDirectory() as td:
            n = LocalNotifier(td, echo=False, max_lines=3)
            for i in range(5):
                n.push(f"<b>SOL</b> hedefe ulaştı {i}", kind="sonuc", symbol="SOLUSDT")
            rec = n.recent(10)
            self.assertEqual(len(rec), 3)
            self.assertEqual(rec[-1]["text"], "SOL hedefe ulaştı 4")
            self.assertEqual(rec[-1]["kind"], "sonuc")

    def test_10_no_messaging_service_or_secret_in_code_and_config(self):
        import re
        banned = re.compile(r"telegram|bot_token|api\.telegram\.org", re.I)
        token_like = re.compile(r"[0-9]{8,10}:[A-Za-z0-9_-]{35}")
        files = [PROJECT_DIR / "main.py", PROJECT_DIR / "config.json"] + sorted((PROJECT_DIR / "agents").glob("*.py"))
        for fp in files:
            text = fp.read_text(encoding="utf-8")
            self.assertIsNone(banned.search(text), f"{fp.name} içinde mesajlaşma servisi izi var")
            self.assertIsNone(token_like.search(text), f"{fp.name} içinde token benzeri değer var")
        self.assertFalse((PROJECT_DIR / "agents" / "telegram_agent.py").exists())
        with open(PROJECT_DIR / "config.json", encoding="utf-8") as f:
            cfg = json.load(f)
        self.assertNotIn("telegram", cfg)
        self.assertEqual(len(cfg["watchlist_symbols"]), 10)

    def test_11_no_credentials_env_loading_or_unprotected_secret_patterns(self):
        import re
        secret_patterns = re.compile(
            r"(-----BEGIN [A-Z ]*PRIVATE KEY-----|"
            r"\bghp_[A-Za-z0-9]{20,}\b|"
            r"\bgithub_pat_[A-Za-z0-9_]{20,}\b|"
            r"\bAKIA[0-9A-Z]{16}\b|"
            r"\bAIza[0-9A-Za-z_-]{35}\b|"
            r"\bsk-[A-Za-z0-9]{20,}\b|"
            r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b)"
        )
        env_reader = re.compile(r"(load_dotenv|python-dotenv|\bos\.environ\b|\bos\.getenv\b)")
        files = [PROJECT_DIR / "main.py", PROJECT_DIR / "config.json"] + sorted((PROJECT_DIR / "agents").glob("*.py"))
        for fp in files:
            text = fp.read_text(encoding="utf-8")
            self.assertIsNone(secret_patterns.search(text), f"{fp.name} içinde gizli anahtar kalıbı bulundu")
            self.assertIsNone(env_reader.search(text), f"{fp.name} içinde ortam/.env okuyucu bulundu")

        gitignore = (PROJECT_DIR / ".gitignore").read_text(encoding="utf-8")
        for required in (".env", ".env.*", "*.keystore", "*.jks", "key.properties", "*.db", "*.sqlite", "/data/"):
            self.assertIn(required, gitignore, f".gitignore içinde {required} kuralı eksik")


class TestCoordinationAndResilience(unittest.TestCase):

    def setUp(self):
        with open(PROJECT_DIR / "config.json", "r", encoding="utf-8") as f:
            self.config = json.load(f)
        self.bars = make_synthetic_bars(120, start_price=100.0)

    def test_11_trailing_stop_persists_after_initial_breakeven(self):
        """Alerts: +1R breakeven sonrası gelen ikinci fiyat yükselişinde trailing stop diske kalıcı yazılmalı."""
        with tempfile.TemporaryDirectory() as tmpdir:
            pf_path = os.path.join(tmpdir, "portfolio.json")
            log_path = os.path.join(tmpdir, "broker_log.json")
            pf = reset_portfolio(500.0, path=pf_path)

            plan = {
                "symbol": "SOLUSDT",
                "setup": "orb",
                "interval": "5m",
                "bar_start": "2026-03-10 09:55",
                "entry": 100.0,
                "stop": 95.0,
                "target": 125.0,
                "breakeven_trigger": 105.0,
                "reward_to_risk": 5.0,
                "flat_by": "2099-01-01T00:00:00Z",
            }
            budget_doc = size_position(plan=plan, config=self.config, portfolio=pf, live_price=100.0)
            order = budget_doc["orders"][0]
            risk_doc = check_order_risk(
                order=order,
                config=self.config,
                portfolio=pf,
                news_report={"veto": False},
                whale_report={"veto": False},
                timemachine_report={"approved": True},
            )
            execute_paper_buy(
                order=order,
                risk_doc=risk_doc,
                config=self.config,
                portfolio_path=pf_path,
                log_path=log_path,
            )

            # 1. adım: Fiyat 106 -> initial breakeven move
            mon1 = monitor_open_positions(
                config=self.config,
                portfolio_path=pf_path,
                log_path=log_path,
                live_prices_override={"SOLUSDT": 106.0},
            )
            self.assertEqual(len(mon1["breakeven_events"]), 1)
            stop_after_1 = load_portfolio(self.config, path=pf_path)["positions"][0]["stop_loss"]

            # 2. adım: Fiyat 115 -> trailing stop yukarı çekilmeli ve diske yazılmalı
            mon2 = monitor_open_positions(
                config=self.config,
                portfolio_path=pf_path,
                log_path=log_path,
                live_prices_override={"SOLUSDT": 115.0},
            )
            self.assertEqual(len(mon2["breakeven_events"]), 0)
            stop_after_2 = load_portfolio(self.config, path=pf_path)["positions"][0]["stop_loss"]
            self.assertGreater(stop_after_2, stop_after_1)
            self.assertAlmostEqual(stop_after_2, 110.0, places=4)

    def test_12_risk_gate_enforces_veto_contract_and_duplicate_bar_idempotency(self):
        """Risk Gate: haber/balina vetosu, boş TimeMachine, miktar tutarsızlığı ve aynı mum tekrarını engellemeli."""
        hit = analyze_symbol_setups("SOLUSDT", self.bars, or_minutes=15)
        entry_doc = check_entry(
            symbol="SOLUSDT",
            setup=hit["primary_setup"],
            level=hit["level"],
            interval="5m",
            or_minutes=15,
            bars=self.bars,
            write_path=None,
        )
        plan = build_exit_plan(entry_doc=entry_doc, config=self.config, stop_rule="auto", write_path=None)
        self.assertEqual(plan["bar_start"], entry_doc["bar_start"])
        self.assertRegex(plan["flat_by"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")

        pf = {"cash": 500.0, "total_equity": 500.0, "positions": [], "closed_trades": []}
        order = size_position(plan=plan, config=self.config, portfolio=pf, live_price=plan["entry"], write_path=None)["orders"][0]

        # Boş timemachine raporu fail-closed olmalı
        r_empty_tm = check_order_risk(
            order=order, config=self.config, portfolio=pf,
            news_report={"veto": False}, whale_report={"veto": False}, timemachine_report={}, write_path=None,
        )
        self.assertEqual(r_empty_tm["verdict"], "BLOCK")

        # Haber vetosu
        r_news = check_order_risk(
            order=order, config=self.config, portfolio=pf,
            news_report={"veto": True, "veto_reason": "hack_exploit"}, whale_report={"veto": False},
            timemachine_report={"approved": True}, write_path=None,
        )
        self.assertEqual(r_news["verdict"], "BLOCK")
        self.assertTrue(any("news_veto" in r for r in r_news["reasons"]))

        # Miktar tutarsızlığı (qty != qty_num)
        tampered = json.loads(json.dumps(order))
        tampered["qty_num"] = float(order["qty_num"]) + 10.0
        r_tamper = check_order_risk(
            order=tampered, config=self.config, portfolio=pf,
            news_report={"veto": False}, whale_report={"veto": False},
            timemachine_report={"approved": True}, write_path=None,
        )
        self.assertEqual(r_tamper["verdict"], "BLOCK")

        # Aynı kapanış mumundan kapanmış işlem varsa duplicate_bar ile engellenmeli
        pf_same_bar = {
            "cash": 500.0,
            "total_equity": 500.0,
            "positions": [],
            "closed_trades": [{
                "symbol": "SOLUSDT",
                "interval": "5m",
                "entry_bar_start": entry_doc["bar_start"],
                "closed_at": "2020-01-01T00:00:00Z",
                "pnl_usd": 5.0,
            }],
        }
        r_dup = check_order_risk(
            order=order, config=self.config, portfolio=pf_same_bar,
            news_report={"veto": False}, whale_report={"veto": False},
            timemachine_report={"approved": True}, write_path=None,
        )
        self.assertEqual(r_dup["verdict"], "BLOCK")
        self.assertTrue(any("duplicate_bar" in r for r in r_dup["reasons"]))

    def test_13_orchestrator_partial_failure_resilience_and_cooldown(self):
        """Orkestratör: tek adaydaki veri/haber hatası taramayı çökertmemeli; aynı mum ve stop cooldown engellemeli."""
        import datetime as dt
        from unittest.mock import patch
        import main as main_mod
        from agents.market_data import MarketDataError

        with tempfile.TemporaryDirectory() as tmpdir:
            cfg_path = os.path.join(tmpdir, "config.json")
            with open(cfg_path, "w", encoding="utf-8") as fh:
                json.dump(self.config, fh)

            orch = main_mod.MultiAgentOrchestrator(config_path=cfg_path)
            orch.data_dir = tmpdir
            orch.portfolio_path = os.path.join(tmpdir, "portfolio.json")
            orch.log_path = os.path.join(tmpdir, "broker_log.json")
            pf = reset_portfolio(500.0, path=orch.portfolio_path)

            # 1. Kısmi veri hatası: fetch_klines patlasa bile evaluate_candidate_pipeline düzgün dict döner
            with patch.object(main_mod, "fetch_klines", side_effect=MarketDataError("timeout")):
                res = orch.evaluate_candidate_pipeline({"symbol": "SOLUSDT", "bar_time": "2026-03-10 09:55"}, pf)
            self.assertEqual(res["status"], "error")
            self.assertEqual(res["stage"], "data")

            # 2. Haber/Balina beklenmedik hata verse bile çökmez, güvenli varsayılanla devam edip TimeMachine/Entry akışını bozmaz
            kdata = {"symbol": "SOLUSDT", "interval": "5m", "bars": self.bars, "forming": None, "last_price": self.bars[-1]["c"]}
            with patch.object(main_mod, "fetch_klines", return_value=kdata), \
                 patch.object(main_mod, "check_symbol_news", side_effect=RuntimeError("rss down")), \
                 patch.object(main_mod, "analyze_whale_and_orderbook", side_effect=RuntimeError("depth down")):
                res_deg = orch.evaluate_candidate_pipeline(
                    {"symbol": "SOLUSDT", "primary_setup": "orb", "level": 100.5, "bar_time": "2026-03-10 09:55"},
                    pf,
                    execute_if_pass=False,
                )
            self.assertIn(res_deg["stage"], ("ready", "timemachine", "entry", "exit", "budget", "risk"))

            # 3. Stop sonrası cooldown kontrolü
            recent_iso = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            pf_cd = {
                "cash": 450.0,
                "total_equity": 450.0,
                "positions": [],
                "closed_trades": [{
                    "symbol": "SOLUSDT",
                    "interval": "5m",
                    "entry_bar_start": "2026-03-10 09:00",
                    "exit_reason": "STOP_LOSS (Zarar Kes)",
                    "closed_at": recent_iso,
                    "pnl_usd": -25.0,
                }],
            }
            res_cd = orch.evaluate_candidate_pipeline(
                {"symbol": "SOLUSDT", "bar_time": "2026-03-10 09:55"},
                pf_cd,
                execute_if_pass=True,
            )
            self.assertEqual(res_cd["stage"], "cooldown")
            self.assertEqual(res_cd["status"], "blocked")

    def test_14_financial_edge_cases_in_entry_exit_budget_and_risk_agents(self):
        """Finansal sınır durumları: NaN fail-closed, floor miktar, sahte R:R/notional engeli, sıfır fiyat koruması."""
        from agents.exit_agent import ExitPlanError
        from agents.budget_agent import BudgetError

        # 1. Entry: level=0 veya negatif kapanışta ZeroDivisionError fırlatmadan no-data dönmeli
        bad_entry = check_entry(
            symbol="SOLUSDT",
            setup="orb",
            level=0.0,
            interval="5m",
            bars=self.bars,
            write_path=None,
        )
        self.assertEqual(bad_entry["status"], "no-data")

        # 2. Exit: geçersiz target_r / pct kuralı reddedilmeli, aşırı geniş stop %6 tavanına çekilmeli
        hit = analyze_symbol_setups("SOLUSDT", self.bars, or_minutes=15)
        entry_doc = check_entry(
            symbol="SOLUSDT",
            setup=hit["primary_setup"],
            level=hit["level"],
            interval="5m",
            bars=self.bars,
            write_path=None,
        )
        with self.assertRaises(ExitPlanError):
            build_exit_plan(entry_doc=entry_doc, config=self.config, target_r=0.0, write_path=None)
        with self.assertRaises(ExitPlanError):
            build_exit_plan(entry_doc=entry_doc, config=self.config, stop_rule="pct:abc", write_path=None)

        capped_plan = build_exit_plan(entry_doc=entry_doc, config=self.config, stop_rule="pct:15", write_path=None)
        self.assertLessEqual(capped_plan["stop_pct"], 6.05)
        self.assertGreater(capped_plan["target"], capped_plan["entry"])

        # 3. Budget: floor yuvarlama sayesinde kullanılabilir nakit tamponu veya maks zarar sınırı aşılmamalı
        pf = {"cash": 500.0, "total_equity": 500.0, "positions": [], "closed_trades": []}
        tight_plan = {
            "symbol": "BTCUSDT",
            "setup": "orb",
            "entry": 73506.0,
            "stop": 71300.0,
            "target": 78500.0,
            "breakeven_trigger": 75712.0,
            "flat_by": "2099-01-01T00:00:00Z",
        }
        b_doc = size_position(plan=tight_plan, config=self.config, portfolio=pf, live_price=73506.0, write_path=None)
        self.assertIsNone(b_doc["refusal"])
        self.assertLessEqual(b_doc["max_loss_usd"], 50.0)
        self.assertLessEqual(b_doc["total_cost_usd"], 450.0 + 0.01)

        with self.assertRaises(BudgetError):
            size_position(
                plan={"symbol": "BTCUSDT", "entry": -10.0, "stop": -20.0, "target": -5.0},
                config=self.config,
                portfolio=pf,
                write_path=None,
            )

        # 4. Risk: NaN ve şişirilmiş sahte R:R / notional değerleri fail-closed BLOCK olmalı
        order = b_doc["orders"][0]
        nan_order = json.loads(json.dumps(order))
        nan_order["notional_usd"] = float("nan")
        r_nan = check_order_risk(
            order=nan_order,
            config=self.config,
            portfolio=pf,
            news_report={"veto": False},
            whale_report={"veto": False},
            timemachine_report={"approved": True},
            write_path=None,
        )
        self.assertEqual(r_nan["verdict"], "BLOCK")

        spoof_rr_order = json.loads(json.dumps(order))
        spoof_rr_order["take_profit_limit_price"] = str(73506.0 + 500.0)  # gerçek R:R < 0.25
        spoof_rr_order["plan"]["reward_risk"] = 3.0  # sahte yüksek R:R beyanı
        r_spoof = check_order_risk(
            order=spoof_rr_order,
            config=self.config,
            portfolio=pf,
            news_report={"veto": False},
            whale_report={"veto": False},
            timemachine_report={"approved": True},
            write_path=None,
        )
        self.assertEqual(r_spoof["verdict"], "BLOCK")
        self.assertTrue(any("reward_risk" in r for r in r_spoof["reasons"]))

    def test_15_timemachine_statistical_edge_cases(self):
        """TimeMachine: sıfır/negatif replays, bozuk mum havuzu ve çift uzunluklu yüzdelik interpolasyonu."""
        from agents.timemachine_agent import (
            TimeMachineError,
            _pct,
            build_ratio_pool,
            evaluate_verdict,
            simulate_monte_carlo,
        )

        # Doğrusal interpolasyonlu yüzdelik dilim: [10, 20, 30, 40] için medyan 25.0 olmalı
        self.assertAlmostEqual(_pct([10.0, 20.0, 30.0, 40.0], 0.50), 25.0, places=6)
        self.assertAlmostEqual(_pct([10.0], 0.95), 10.0, places=6)
        self.assertEqual(_pct([], 0.50), 0.0)

        pool = build_ratio_pool(self.bars, session_len=12)
        with self.assertRaises(TimeMachineError):
            simulate_monte_carlo(pool, entry=100.0, stop=98.0, target=104.0, replays=0)
        with self.assertRaises(TimeMachineError):
            simulate_monte_carlo(pool, entry=100.0, stop=98.0, target=104.0, bars_to_replay=0)

        bad_bars = [
            {"t": i * 300, "o": 0.0, "h": 0.0, "l": 0.0, "c": 0.0, "v": 0.0}
            for i in range(70)
        ]
        with self.assertRaises(TimeMachineError):
            build_ratio_pool(bad_bars, session_len=12)

        verdict, approved, win_share, even_share = evaluate_verdict(
            {"p_target": 0.0, "p_stop": 0.0, "r_at_target": -1.0, "avg_R": 0.0, "p_green": 0.0}
        )
        self.assertFalse(approved)
        self.assertEqual(win_share, 0.0)
        self.assertAlmostEqual(even_share, 0.5, places=4)

    def test_16_security_xxe_https_and_symbol_validation(self):
        """Güvenlik: XXE/DTD engelleme, HTTPS/yönlendirme doğrulaması, boyut sınırı ve sembol doğrulaması."""
        from unittest.mock import patch
        from agents.market_data import MarketDataError, http_get_json, normalize_symbol
        from agents.news_agent import _safe_parse_rss_xml

        # 1. XXE / Billion Laughs DTD bildirimleri reddedilmeli
        xxe_payload = (
            b'<?xml version="1.0"?>'
            b'<!DOCTYPE foo [<!ENTITY lol "lol"><!ENTITY lol2 "&lol;&lol;">]>'
            b'<rss><channel><item><title>&lol2;</title></item></channel></rss>'
        )
        with self.assertRaises(ValueError):
            _safe_parse_rss_xml(xxe_payload)

        # CDATA içinde metin olarak gecen DOCTYPE geçerli RSS'i bozmamalı
        valid_rss = (
            b'<?xml version="1.0" encoding="UTF-8"?>'
            b'<rss><channel><item><title><![CDATA[BTC <!DOCTYPE> news]]></title></item></channel></rss>'
        )
        root = _safe_parse_rss_xml(valid_rss)
        self.assertEqual(len(list(root.iter("item"))), 1)

        # 2. Sembol enjeksiyonu reddedilmeli
        for bad_sym in ("BTC?limit=1", "../ETH", "SOL&x=1", ""):
            with self.assertRaises(MarketDataError):
                normalize_symbol(bad_sym)

        # 3. HTTP (HTTPS dışı) URL reddedilmeli
        with self.assertRaises(MarketDataError):
            http_get_json("http://api.binance.com/api/v3/ticker/price")

        # 4. HTTPS dışı yönlendirme ve boyut sınırı engellenmeli
        class _FakeResp:
            def __init__(self, body: bytes, final_url: str):
                self._body = body
                self._url = final_url

            def geturl(self):
                return self._url

            def read(self, n=-1):
                return self._body[:n] if n >= 0 else self._body

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        with patch("urllib.request.urlopen", return_value=_FakeResp(b"{}", "http://evil.example.com/")):
            with self.assertRaises(MarketDataError):
                http_get_json("https://api.binance.com/api/v3/ticker/price")

        with patch("urllib.request.urlopen", return_value=_FakeResp(b'{"a":123456}', "https://api.binance.com/x")):
            with self.assertRaises(MarketDataError):
                http_get_json("https://api.binance.com/x", max_bytes=5)


if __name__ == "__main__":
    unittest.main()
