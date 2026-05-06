# walkForward
Walkforward analysis script for mt5


!!! DONT TOUCH INTERNAL VARIBLES SECTION
<img width="892" height="332" alt="image" src="https://github.com/user-attachments/assets/22b53eb4-c137-4185-ad6b-7b015501fd3a" />



Walk-Forward Donchian EA (v4) - Open Source MQL5
An open-source, mechanical algorithmic trading robot (Expert Advisor) based on Donchian Channels, developed for the MetaTrader 5 (MQL5) platform. This system executes trades by analyzing market volatility and price breakouts, and is fully integrated with the WalkForwardAnalysis2.mqh library for forward-testing optimization methodologies.

🚀 Key Features & Algorithm Design
Dynamic Timeframe Detection: The strategy is not bound by rigid clock-based time windows. It dynamically calculates execution periods based on the specific graphical timeframe selected in the parameters (e.g., M1 or M5).

Tick-Based Dynamic Trailing Stop (TSL): The stop-loss and profit protection mechanisms do not wait for new bar formations. They actively monitor price changes and calculate adjustments on every single tick (within the OnTick loop) for immediate response to sudden market movements.

Advanced Optimization & Filtering (WFA): Specifically designed for periodic Walk-Forward testing to prevent overfitting to historical data. It features a custom OnTester score based on the Profit/Drawdown ratio (similar to a Recovery Factor) to prioritize stable systems during genetic optimization.

Extended Filter Options: Includes ATR and ADX-based volatility filters, alongside single (EMA) and dual (Fast/Slow EMA) moving average filters to accurately confirm trend direction before entry.

Dynamic Channel & Risk Management: Channel expansion is capped using a maximum point limit (MaxChannel_Pts). Entry distances and stop-loss levels are dynamically calculated using multipliers (Entry_Multiplier, SL_Multiplier) based on the channel's current structural range.

⚙️ Compilation and Installation
Copy the walkforward-donchian4.mq5 source code into the MQL5/Experts/ directory of your MetaTrader 5 data folder.

Ensure that the WalkForwardAnalysis2.mqh and the standard <Trade\Trade.mqh> libraries are present in your MQL5/Include/ folder for successful compilation.

Open MetaEditor and compile the code (F7).

Drag and drop the compiled Expert Advisor onto your desired chart, configure your fixed lot size or dynamic risk percentage (RiskPercent), and enable the "Algo Trading" button on the platform.


