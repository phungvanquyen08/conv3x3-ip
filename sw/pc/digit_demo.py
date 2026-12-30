"""INT8 CNN Digit Recognition Demo for EBAZ4205.

The PC only draws the digit and shows results. The whole inference runs on the kit:
conv3x3_ip extracts 196 features, the ARM core computes the 196x10 linear layer and
decides the digit. The PC recomputes the same numbers only to cross-check.
"""
from __future__ import annotations

import threading
from typing import Optional

import numpy as np
from PIL import Image

import tkinter as tk
from tkinter import messagebox, ttk

import matplotlib
matplotlib.use("TkAgg")
from matplotlib.backends.backend_tkagg import FigureCanvasTkAgg
from matplotlib.figure import Figure

from serial.tools import list_ports

from fpga_link import FpgaClient, KitResult, PcModel

CLASSIFY_ITERS = 100


def normalize_to_digit16(img16: np.ndarray) -> np.ndarray:
    """Match sklearn digits layout: full 8-row height, centered width (2..6 cols), 2x2 upsample."""
    arr = np.clip(np.asarray(img16, dtype=np.float32), 0.0, 64.0)
    max_val = float(arr.max())
    if max_val < 1.0:
        return np.zeros((16, 16), dtype=np.int8)

    mask = arr >= max(8.0, 0.25 * max_val)
    ys, xs = np.where(mask)
    if len(ys) == 0:
        return np.zeros((16, 16), dtype=np.int8)

    crop = arr[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    h, w = crop.shape
    new_h = 8
    new_w = max(2, min(6, int(round(8.0 * w / h))))

    pil = Image.fromarray(np.clip(crop * (255.0 / max_val), 0, 255).astype(np.uint8), mode="L")
    pil_r = pil.resize((new_w, new_h), resample=Image.Resampling.BILINEAR)
    arr8 = np.zeros((8, 8), dtype=np.float32)
    x0 = (8 - new_w) // 2
    arr8[:, x0:x0 + new_w] = np.asarray(pil_r, dtype=np.float32)
    m8 = float(arr8.max())
    if m8 > 0.0:
        arr8 = np.rint(arr8 * (64.0 / m8))
    arr8_i = np.clip(arr8, 0, 64).astype(np.int8)
    return np.repeat(np.repeat(arr8_i, 2, axis=0), 2, axis=1)


# ==================== MINIMAL TKINTER GUI ====================
class DigitDemoApp:
    BG = "#F4F6F9"
    CARD = "#FFFFFF"
    BORDER = "#DCE1E8"
    TEXT = "#1E293B"
    MUTED = "#64748B"
    ACCENT = "#2563EB"
    GREEN = "#16A34A"
    RED = "#DC2626"

    GRID_N = 16
    CELL = 18
    CANVAS_PX = GRID_N * CELL  # 288x288

    def __init__(self, root: tk.Tk) -> None:
        self.root = root
        self.root.title("EBAZ4205 · Conv3x3 Digit Recognition Demo")
        self.root.configure(bg=self.BG)
        self.root.geometry("1020x740")
        self.root.minsize(960, 720)

        self.model = PcModel()
        self.client = FpgaClient()
        self.busy = False

        self.raw_img = np.zeros((16, 16), dtype=np.float32)
        self.port_var = tk.StringVar(value="COM3")
        self.status_var = tk.StringVar(value="DISCONNECTED")

        self.pred_var = tk.StringVar(value="—")
        self.arm_match_var = tk.StringVar(value="FPGA = ARM C : —")
        self.pc_match_var = tk.StringVar(value="Kit = PC     : —")
        self.cycles_var = tk.StringVar(value="IP cycles    : —")

        self.time_rows = [
            ("Conv, C on ARM", tk.StringVar(value="—")),
            ("Conv, optimized C", tk.StringVar(value="—")),
            ("Conv, FPGA core only", tk.StringVar(value="—")),
            ("Conv, FPGA with AXI", tk.StringVar(value="—")),
            ("Linear layer on ARM", tk.StringVar(value="—")),
            ("Full inference on kit", tk.StringVar(value="—")),
            ("Speedup vs optimized C", tk.StringVar(value="—")),
        ]

        self.msg_var = tk.StringVar(value="Ready. Connect COM3, draw a digit (0–9), and click Classify on FPGA.")

        self._build_ui()
        self._refresh_ports()
        self._draw_canvas()
        self._update_scores(np.zeros(10, dtype=np.int64), None, "Draw a digit and click Classify")
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)

    def _card(self, parent: tk.Widget, title: str) -> tk.Frame:
        outer = tk.Frame(parent, bg=self.CARD, highlightbackground=self.BORDER, highlightthickness=1)
        tk.Label(
            outer, text=title, bg=self.CARD, fg=self.TEXT,
            font=("Segoe UI", 10, "bold"), anchor="w", padx=12, pady=8,
        ).pack(fill="x")
        tk.Frame(outer, bg=self.BORDER, height=1).pack(fill="x")
        body = tk.Frame(outer, bg=self.CARD, padx=14, pady=12)
        body.pack(fill="both", expand=True)
        return body

    def _build_ui(self) -> None:
        # Top bar
        top = tk.Frame(self.root, bg="#0F172A", padx=14, pady=9)
        top.pack(fill="x")

        tk.Label(
            top, text="FPGA Conv3x3 INT8 CNN · Digit Recognition (0–9)",
            bg="#0F172A", fg="#FFFFFF", font=("Segoe UI", 12, "bold"),
        ).pack(side="left")

        right_top = tk.Frame(top, bg="#0F172A")
        right_top.pack(side="right")

        tk.Label(right_top, text="Port:", bg="#0F172A", fg="#CBD5E1", font=("Segoe UI", 9)).pack(side="left", padx=(0, 4))
        self.port_combo = ttk.Combobox(right_top, textvariable=self.port_var, width=9, state="readonly")
        self.port_combo.pack(side="left", padx=(0, 6))
        ttk.Button(right_top, text="Refresh", command=self._refresh_ports, width=8).pack(side="left", padx=(0, 6))

        self.conn_btn = tk.Button(
            right_top, text="Connect", command=self._toggle_connect,
            bg=self.ACCENT, fg="white", relief="flat", font=("Segoe UI", 9, "bold"),
            padx=12, pady=3, cursor="hand2",
        )
        self.conn_btn.pack(side="left", padx=(0, 10))

        self.badge = tk.Label(
            right_top, textvariable=self.status_var, bg="#334155", fg="#F8FAFC",
            font=("Segoe UI", 9, "bold"), padx=10, pady=4,
        )
        self.badge.pack(side="left")

        # Main 2-column body
        main = tk.Frame(self.root, bg=self.BG, padx=12, pady=12)
        main.pack(fill="both", expand=True)
        main.columnconfigure(0, weight=0)
        main.columnconfigure(1, weight=1)
        main.rowconfigure(0, weight=1)

        # ---- Left Column: Drawing Canvas ----
        left_wrap = tk.Frame(main, bg=self.BG)
        left_wrap.grid(row=0, column=0, sticky="ns", padx=(0, 12))
        left = self._card(left_wrap, "Draw Digit (0–9)")
        left.master.pack(fill="both", expand=True)

        self.canvas = tk.Canvas(
            left, width=self.CANVAS_PX, height=self.CANVAS_PX,
            bg="#000000", highlightthickness=1, highlightbackground="#334155", cursor="crosshair",
        )
        self.canvas.pack()
        self.canvas.bind("<B1-Motion>", lambda e: self._paint(e, erase=False))
        self.canvas.bind("<Button-1>", lambda e: self._paint(e, erase=False))
        self.canvas.bind("<B3-Motion>", lambda e: self._paint(e, erase=True))
        self.canvas.bind("<Button-3>", lambda e: self._paint(e, erase=True))

        tk.Label(
            left, text="Left-drag: draw  ·  Right-drag: erase",
            bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 8),
        ).pack(pady=(6, 12))

        self.classify_btn = tk.Button(
            left, text="Classify on FPGA", command=self._start_classify,
            bg=self.ACCENT, fg="white", relief="flat", font=("Segoe UI", 10, "bold"),
            pady=9, cursor="hand2",
        )
        self.classify_btn.pack(fill="x", pady=(0, 8))

        self.clear_btn = ttk.Button(left, text="Clear", command=self._clear_canvas)
        self.clear_btn.pack(fill="x")

        sent = tk.Frame(left, bg=self.CARD)
        sent.pack(fill="x", pady=(12, 0))
        self.sent_canvas = tk.Canvas(sent, width=96, height=96, bg="#000000",
                                     highlightthickness=1, highlightbackground="#334155")
        self.sent_canvas.pack(side="left")
        tk.Label(sent, text="Image sent to the kit\n(scaled and centered\nlike training data)",
                 bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 8), justify="left").pack(side="left", padx=10)

        tk.Label(
            left, text="Close Vitis Serial Terminal before Connect.",
            bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 8),
        ).pack(side="bottom", pady=(10, 0))

        # ---- Right Column: Prediction/Timing + Linear Scores ----
        right_wrap = tk.Frame(main, bg=self.BG)
        right_wrap.grid(row=0, column=1, sticky="nsew")
        right_wrap.rowconfigure(0, weight=0)
        right_wrap.rowconfigure(1, weight=1)
        right_wrap.columnconfigure(0, weight=1)

        # Top right card: Prediction + Single-Frame Timing
        top_card = self._card(right_wrap, f"Result from kit, average of {CLASSIFY_ITERS} runs")
        top_card.master.grid(row=0, column=0, sticky="ew", pady=(0, 12))
        top_card.columnconfigure(0, weight=1)
        top_card.columnconfigure(1, weight=0)
        top_card.columnconfigure(2, weight=1)

        pred_col = tk.Frame(top_card, bg=self.CARD)
        pred_col.grid(row=0, column=0, sticky="nsew", padx=(0, 12))

        pred_row = tk.Frame(pred_col, bg=self.CARD)
        pred_row.pack(anchor="w")
        tk.Label(pred_row, text="Kit says:", bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 10)).pack(side="left", anchor="s", pady=(0, 10))
        tk.Label(pred_row, textvariable=self.pred_var, bg=self.CARD, fg=self.GREEN, font=("Segoe UI", 42, "bold")).pack(side="left", padx=(12, 0))

        for var in (self.arm_match_var, self.pc_match_var, self.cycles_var):
            tk.Label(pred_col, textvariable=var, bg=self.CARD, fg=self.TEXT, font=("Consolas", 9), anchor="w").pack(fill="x", pady=1)

        tk.Frame(top_card, bg=self.BORDER, width=1).grid(row=0, column=1, sticky="ns", padx=8)

        time_col = tk.Frame(top_card, bg=self.CARD)
        time_col.grid(row=0, column=2, sticky="nsew", padx=(12, 0))
        time_col.columnconfigure(0, weight=1)
        time_col.columnconfigure(1, weight=1)

        for idx, (lbl, var) in enumerate(self.time_rows):
            tk.Label(time_col, text=lbl, bg=self.CARD, fg=self.MUTED, font=("Segoe UI", 9), anchor="w").grid(row=idx, column=0, sticky="w", pady=2)
            color = self.GREEN if "Speedup" in lbl else self.TEXT
            tk.Label(time_col, textvariable=var, bg=self.CARD, fg=color, font=("Consolas", 9, "bold"), anchor="e").grid(row=idx, column=1, sticky="e", pady=2)

        # Bottom right card: Linear Classifier Scores (0-9)
        score_card = self._card(right_wrap, "Scores computed by ARM on the kit")
        score_card.master.grid(row=1, column=0, sticky="nsew")

        self.fig = Figure(figsize=(5.6, 2.7), dpi=100, facecolor=self.CARD)
        self.ax_scores = self.fig.add_subplot(111)
        self.fig.subplots_adjust(left=0.14, right=0.97, top=0.86, bottom=0.15)
        self.fig_canvas = FigureCanvasTkAgg(self.fig, master=score_card)
        self.fig_canvas.get_tk_widget().pack(fill="both", expand=True)

        # Footer status bar
        foot = tk.Frame(self.root, bg="#E2E8F0", padx=12, pady=5)
        foot.pack(side="bottom", fill="x", before=main)
        tk.Label(foot, textvariable=self.msg_var, bg="#E2E8F0", fg=self.TEXT, font=("Segoe UI", 9), anchor="w").pack(side="left")

    # ---------- CANVAS ----------
    def _draw_canvas(self) -> None:
        self.canvas.delete("all")
        for r in range(16):
            for c in range(16):
                v = int(np.clip(self.raw_img[r, c] * (255.0 / 64.0), 0, 255))
                color = f"#{v:02x}{v:02x}{v:02x}"
                x0, y0 = c * self.CELL, r * self.CELL
                self.canvas.create_rectangle(x0, y0, x0 + self.CELL, y0 + self.CELL, fill=color, outline="#1E293B")

    def _draw_sent(self, img16: np.ndarray) -> None:
        self.sent_canvas.delete("all")
        for r in range(16):
            for c in range(16):
                v = int(np.clip(int(img16[r, c]) * 255 // 64, 0, 255))
                self.sent_canvas.create_rectangle(c * 6, r * 6, c * 6 + 6, r * 6 + 6,
                                                  fill=f"#{v:02x}{v:02x}{v:02x}", outline="")

    def _paint(self, event: tk.Event, erase: bool) -> None:
        if self.busy:
            return
        cx = event.x / self.CELL
        cy = event.y / self.CELL
        if not (0 <= cx < 16 and 0 <= cy < 16):
            return
        for r in range(16):
            for c in range(16):
                d2 = (c + 0.5 - cx) ** 2 + (r + 0.5 - cy) ** 2
                if erase:
                    if d2 <= 2.6:
                        self.raw_img[r, c] = 0.0
                else:
                    if d2 <= 0.9:
                        self.raw_img[r, c] = 64.0
                    elif d2 <= 1.8:
                        self.raw_img[r, c] = max(self.raw_img[r, c], 36.0)
        self._draw_canvas()

    def _clear_canvas(self) -> None:
        if self.busy:
            return
        self.raw_img.fill(0.0)
        self._draw_canvas()
        self.pred_var.set("—")
        self.arm_match_var.set("FPGA = ARM C : —")
        self.pc_match_var.set("Kit = PC     : —")
        self.cycles_var.set("IP cycles    : —")
        for _, var in self.time_rows:
            var.set("—")
        self.sent_canvas.delete("all")
        self._update_scores(np.zeros(10, dtype=np.int64), None, "Draw a digit and click Classify")
        self.msg_var.set("Canvas cleared.")

    def _update_scores(self, scores: np.ndarray, pred: Optional[int], subtitle: str) -> None:
        self.ax_scores.clear()
        digits = np.arange(10)
        colors = ["#94A3B8"] * 10
        if pred is not None:
            colors[pred] = self.GREEN
        self.ax_scores.bar(digits, scores, color=colors, edgecolor="#475569", linewidth=0.6)
        self.ax_scores.axhline(0, color="#64748B", linewidth=0.8)
        self.ax_scores.set_xticks(digits)
        self.ax_scores.set_title(subtitle, fontsize=10, fontweight="bold", color=self.TEXT)
        self.ax_scores.set_ylabel("INT32 Score", fontsize=9)
        self.ax_scores.grid(axis="y", linestyle="--", alpha=0.35)
        self.ax_scores.tick_params(labelsize=9)
        self.fig_canvas.draw_idle()

    # ---------- SERIAL CONNECTION ----------
    def _refresh_ports(self) -> None:
        ports = [p.device for p in list_ports.comports()]
        self.port_combo["values"] = ports
        if "COM3" in ports:
            self.port_var.set("COM3")
        elif ports and self.port_var.get() not in ports:
            self.port_var.set(ports[0])

    def _toggle_connect(self) -> None:
        if self.busy:
            return
        if self.client.connected:
            self.client.disconnect()
            self.status_var.set("DISCONNECTED")
            self.badge.configure(bg="#334155")
            self.conn_btn.configure(text="Connect", bg=self.ACCENT)
            self.msg_var.set("Disconnected.")
            return

        port = self.port_var.get().strip()
        if not port:
            messagebox.showwarning("COM Port", "Please select a COM port first.")
            return
        try:
            info = self.client.connect(port)
            opt_txt = "-O2 (Release)" if info.optimized else "-O0 (Debug)"
            self.status_var.set(f"● EBAZ4205 · LANES={info.lanes} · {info.pl_mhz} MHz · {opt_txt}")
            self.badge.configure(bg=self.GREEN)
            self.conn_btn.configure(text="Disconnect", bg=self.RED)
            self.msg_var.set(f"Connected to {port}. Global Timer = {info.timer_hz:,} Hz.")
        except Exception as exc:
            messagebox.showerror(
                "Connection Failed",
                f"Could not connect to {port}:\n{exc}\n\n"
                "Make sure Vitis Serial Terminal is closed and the program is running on EBAZ4205.",
            )

    def _set_busy(self, state: bool) -> None:
        self.busy = state
        s = "disabled" if state else "normal"
        self.classify_btn.configure(state=s)
        self.clear_btn.configure(state=s)
        self.conn_btn.configure(state=s)

    # ---------- CLASSIFY ACTION ----------
    def _start_classify(self) -> None:
        if self.busy:
            return
        if not self.client.connected:
            messagebox.showwarning("Not Connected", "Please click Connect (COM3) first.")
            return
        img16 = normalize_to_digit16(self.raw_img)
        if int(img16.max()) == 0:
            messagebox.showinfo("Empty Canvas", "Please draw a digit (0–9) first.")
            return
        self._draw_sent(img16)
        self._set_busy(True)
        self.msg_var.set("Running inference on EBAZ4205...")
        threading.Thread(target=self._worker_classify, args=(img16,), daemon=True).start()

    def _worker_classify(self, img16: np.ndarray) -> None:
        try:
            res = self.client.infer(img16, CLASSIFY_ITERS)
            feat = self.model.features(img16)
            pc_digit, pc_scores = self.model.classify(feat)
            same = (pc_digit == res.digit and np.array_equal(feat, res.features)
                    and np.array_equal(pc_scores, res.scores))
            self.root.after(0, self._on_classify_done, res, same)
        except Exception as exc:
            self.root.after(0, self._on_worker_error, str(exc))

    def _on_classify_done(self, res: KitResult, same_as_pc: bool) -> None:
        self._set_busy(False)
        core_us = res.cycles / float(self.client.info.pl_mhz if self.client.info else 100)
        fpga_us = res.fpga_reuse_us if res.lanes == 4 else res.fpga_us
        full_us = fpga_us + res.head_us

        self.pred_var.set(str(res.digit))
        self.arm_match_var.set(f"FPGA = ARM C : {res.matches}/196")
        self.pc_match_var.set(f"Kit = PC     : {'yes' if same_as_pc else 'NO'}")
        self.cycles_var.set(f"IP cycles    : {res.cycles}")
        values = [res.cpu_us, res.cpu_opt_us, core_us, fpga_us, res.head_us, full_us]
        for (_, var), v in zip(self.time_rows, values):
            var.set(f"{v:.2f} µs")
        speedup = (res.cpu_opt_us + res.head_us) / full_us if full_us > 0 else 0.0
        self.time_rows[-1][1].set(f"{speedup:.2f}×")

        self._update_scores(res.scores, res.digit, f"LANES={res.lanes}, kit says {res.digit}")
        self.msg_var.set(f"Kit recognized '{res.digit}' in {full_us:.2f} µs ({res.cycles} IP cycles).")

    def _on_worker_error(self, err: str) -> None:
        self._set_busy(False)
        self.msg_var.set(f"Error: {err}")
        messagebox.showerror("FPGA Error", err)

    def _on_close(self) -> None:
        self.client.disconnect()
        self.root.destroy()


def main() -> None:
    root = tk.Tk()
    DigitDemoApp(root)
    root.mainloop()


if __name__ == "__main__":
    main()
