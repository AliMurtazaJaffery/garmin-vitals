// MetricInfo.swift
// Plain-language explanations for every health metric shown in the app, plus a
// small reusable info button that reveals the explanation in a popover/tooltip.
// Informational only — not medical advice.

import SwiftUI

struct MetricInfoItem {
    let title: String
    let summary: String
    let detail: String?
}

enum MetricHelp {
    static let items: [String: MetricInfoItem] = [
        // MARK: Body Battery & energy
        "body_battery": MetricInfoItem(
            title: "Body Battery",
            summary: "Garmin's 0–100 estimate of your current energy reserve.",
            detail: "It rises while you rest and sleep and falls with stress, activity and poor recovery, using HRV, resting heart rate, sleep and stress. Rough guide: 70–100 high, 30–69 moderate, below 30 low. Trends matter more than a single reading."
        ),
        "body_battery_high": MetricInfoItem(
            title: "Body Battery high",
            summary: "The highest Body Battery level reached during the day (0–100).",
            detail: "Usually reached after a good night's sleep or a restful period."
        ),
        "body_battery_low": MetricInfoItem(
            title: "Body Battery low",
            summary: "The lowest Body Battery level reached during the day (0–100).",
            detail: "Shows how drained you became before recharging."
        ),
        "body_battery_charged": MetricInfoItem(
            title: "Body Battery charged",
            summary: "Total Body Battery points gained during the day from rest and sleep.",
            detail: "Charging mostly happens overnight; daytime rest adds smaller amounts."
        ),
        "body_battery_drained": MetricInfoItem(
            title: "Body Battery drained",
            summary: "Total Body Battery points spent during the day on activity and stress.",
            detail: "High stress and intense workouts drain more points."
        ),
        "sleep_bb_change": MetricInfoItem(
            title: "Body Battery change (sleep)",
            summary: "How many Body Battery points you gained overnight while sleeping.",
            detail: "A larger positive number means sleep restored more energy."
        ),
        // MARK: Heart & HRV
        "resting_hr": MetricInfoItem(
            title: "Resting heart rate",
            summary: "Your heart rate at rest, in beats per minute (bpm).",
            detail: "Measured during quiet rest or sleep. A lower value generally reflects better cardiovascular fitness and recovery; a rise above your normal baseline can signal fatigue, stress, illness or dehydration."
        ),
        "min_hr": MetricInfoItem(
            title: "Minimum heart rate",
            summary: "The lowest heart rate recorded during the day (bpm).",
            detail: "Usually occurs during deep rest or sleep."
        ),
        "max_hr": MetricInfoItem(
            title: "Maximum heart rate",
            summary: "The highest heart rate recorded during the day (bpm).",
            detail: "Usually during exercise or a stressful moment. It differs from your age-predicted maximum heart rate."
        ),
        "hrv": MetricInfoItem(
            title: "Heart Rate Variability (HRV)",
            summary: "The variation in time between heartbeats, in milliseconds (ms).",
            detail: "Usually measured overnight. Higher HRV generally suggests good recovery and a balanced nervous system, but compare it with your own baseline rather than someone else's. Garmin labels it Balanced, Unbalanced, Low or Poor."
        ),
        "hrv_status": MetricInfoItem(
            title: "HRV status",
            summary: "Garmin's assessment of your overnight HRV against your personal baseline.",
            detail: "Balanced means within your normal range; Unbalanced or Low means below it, which can follow hard training, stress, poor sleep or illness. It needs about 3 weeks of overnight wear to establish a baseline."
        ),
        "hrv_last_night": MetricInfoItem(
            title: "HRV last night",
            summary: "Average HRV during the most recent night, in milliseconds (ms).",
            detail: "This is the nightly value behind your HRV status."
        ),
        "hrv_weekly": MetricInfoItem(
            title: "HRV weekly average",
            summary: "The 7-day rolling average of your overnight HRV (ms).",
            detail: "Smooths out night-to-night noise so you can see the trend."
        ),
        "hrv_five_min_high": MetricInfoItem(
            title: "HRV 5-minute high",
            summary: "The highest 5-minute HRV average recorded overnight (ms).",
            detail: "Peak HRV during the night; useful along with the overnight average."
        ),
        "hrv_baseline": MetricInfoItem(
            title: "HRV baseline",
            summary: "Your personal balanced HRV range (low–high, in ms).",
            detail: "Garmin builds this from your recent weeks of overnight HRV. The nightly value is compared with this range to produce your HRV status."
        ),
        "hrv_feedback": MetricInfoItem(
            title: "HRV feedback",
            summary: "Garmin's short interpretation of last night's HRV.",
            detail: "For example 'HRV balanced' or a note that HRV is below your baseline."
        ),
        // MARK: Stress
        "stress": MetricInfoItem(
            title: "Stress",
            summary: "Garmin's 0–100 stress level based on heart-rate variability.",
            detail: "0–25 is rest, 26–50 low, 51–75 medium and 76–100 high. Physical activity also raises stress readings, so use the daily pattern and trend rather than one number."
        ),
        "stress_max": MetricInfoItem(
            title: "Peak stress",
            summary: "The highest stress level reached during the day (0–100).",
            detail: "A brief peak can come from exercise or a tense moment."
        ),
        "stress_breakdown": MetricInfoItem(
            title: "Stress breakdown",
            summary: "Time spent in rest, low, medium, high and activity stress zones.",
            detail: "Rest stress is time at 0–25 (recovery); low is 26–50; medium 51–75; high 76–100. Activity shows time where movement raised your heart rate."
        ),
        // MARK: Sleep
        "sleep_score": MetricInfoItem(
            title: "Sleep score",
            summary: "Garmin's 0–100 rating of last night's sleep quality.",
            detail: "It combines sleep duration, sleep stages (deep, light, REM), awake time during the night, and sleep stress/restfulness. Roughly: 80–100 excellent, 60–79 good/fair, below 60 poor."
        ),
        "sleep_quality": MetricInfoItem(
            title: "Sleep quality",
            summary: "The word Garmin uses for your sleep score band (Excellent, Good, Fair, Poor).",
            detail: "It is a simpler label for the same 0–100 sleep score."
        ),
        "sleep_duration": MetricInfoItem(
            title: "Sleep duration",
            summary: "Total time asleep last night (excludes awake time in bed).",
            detail: "Most adults do best with 7–9 hours, but individual needs vary. Your Sleep Need is Garmin's personal daily target."
        ),
        "sleep_need": MetricInfoItem(
            title: "Sleep need",
            summary: "Garmin's personal estimate of how much sleep you need.",
            detail: "It adjusts your baseline using recent training load, HRV status, stress and sleep history."
        ),
        "sleep_window": MetricInfoItem(
            title: "Sleep window",
            summary: "When you went to sleep and when you woke up.",
            detail: "Useful for spotting late bedtimes or irregular schedules alongside duration and quality."
        ),
        "deep_sleep": MetricInfoItem(
            title: "Deep sleep",
            summary: "Time spent in deep sleep (slow-wave sleep).",
            detail: "Physically restorative; the body prioritises it after hard training. Typical adult share is roughly 13–23% of sleep, and it declines with age — compare with your own trend."
        ),
        "light_sleep": MetricInfoItem(
            title: "Light sleep",
            summary: "Time spent in light sleep (the largest share of most nights).",
            detail: "Acts as a bridge between deep sleep, REM and brief awakenings."
        ),
        "rem_sleep": MetricInfoItem(
            title: "REM sleep",
            summary: "Time spent in rapid-eye-movement sleep, linked to memory and mood.",
            detail: "Typical adult share is about 20–25% of sleep; it tends to be longer in the later part of the night."
        ),
        "awake_sleep": MetricInfoItem(
            title: "Awake time",
            summary: "Time spent awake after falling asleep.",
            detail: "Brief awakenings are normal. More awake time lowers sleep efficiency and your sleep score."
        ),
        "sleep_avg_hr": MetricInfoItem(
            title: "Average overnight heart rate",
            summary: "Average heart rate while you slept (bpm).",
            detail: "Usually lower than daytime heart rate. A noticeable rise can follow late meals, alcohol, stress or hard training."
        ),
        "sleep_avg_hrv": MetricInfoItem(
            title: "Average overnight HRV",
            summary: "The average HRV recorded during sleep (ms).",
            detail: "The main HRV number Garmin uses for your nightly HRV status."
        ),
        "sleep_avg_respiration": MetricInfoItem(
            title: "Sleep respiration",
            summary: "Average breathing rate while asleep, in breaths per minute (br/min).",
            detail: "Typical resting adult rate is about 12–20 br/min; trends relative to your own normal are most useful."
        ),
        "sleep_stages": MetricInfoItem(
            title: "Sleep stages",
            summary: "Nightly sleep split into Deep, Light, REM and Awake time.",
            detail: "Hover any bar to see total sleep and the exact stage breakdown for that night."
        ),
        "naps": MetricInfoItem(
            title: "Naps",
            summary: "Daytime naps Garmin recorded for the day, with each nap's start, end, duration and source.",
            detail: "Garmin's watch can auto-detect naps, or you can log one manually in Garmin Connect. Naps are kept separate from overnight sleep — Garmin's sleep duration, score and stage totals do not include nap time."
        ),
        // MARK: Activity
        "steps": MetricInfoItem(
            title: "Steps",
            summary: "Total steps recorded for the day.",
            detail: "Includes walking throughout the day plus steps from tracked activities. Your daily step goal is shown in Current Values."
        ),
        "steps_goal": MetricInfoItem(
            title: "Step goal",
            summary: "Garmin's active step goal for the day.",
            detail: "Garmin can adapt this automatically based on your recent activity."
        ),
        "distance": MetricInfoItem(
            title: "Distance",
            summary: "Total distance covered during the day (km).",
            detail: "From daily steps plus GPS activity distance."
        ),
        "floors": MetricInfoItem(
            title: "Floors",
            summary: "Floors climbed up and down during the day.",
            detail: "Based on the watch's barometric altimeter; about 3 m of ascent counts as one floor."
        ),
        "intensity_minutes": MetricInfoItem(
            title: "Intensity minutes",
            summary: "Minutes of moderate and vigorous activity counted toward the weekly goal.",
            detail: "Moderate activity counts 1×; vigorous counts 2×. Garmin's weekly goal is typically 150 intensity minutes."
        ),
        "calories_active": MetricInfoItem(
            title: "Active calories",
            summary: "Calories burned through movement and exercise (kcal).",
            detail: "Excludes your resting metabolism (BMR)."
        ),
        "calories_total": MetricInfoItem(
            title: "Total calories",
            summary: "Resting (BMR) + active calories burned across the day (kcal).",
            detail: "This is energy burned, not calories eaten."
        ),
        "resting_calories": MetricInfoItem(
            title: "Resting calories",
            summary: "Calories your body burns at rest to maintain basic functions (kcal).",
            detail: "Mostly determined by your basal metabolic rate (BMR)."
        ),
        "hydration": MetricInfoItem(
            title: "Hydration",
            summary: "Water logged or estimated for the day (mL) versus Garmin's goal.",
            detail: "Garmin's goal rises with sweat loss and activity. Logging drinks in the Garmin app fills this in."
        ),
        "activities": MetricInfoItem(
            title: "Activities",
            summary: "Recorded workouts and sports sessions (runs, swims, tennis, walks, etc.).",
            detail: "Each activity includes distance, duration, pace, average/max heart rate, calories and elevation when recorded."
        ),
        "activity_analysis": MetricInfoItem(
            title: "Activity Analysis",
            summary: "Breakdown of your Garmin sessions by activity type, with totals, averages, trends and optional AI coaching insights.",
            detail: "Pick a type tab (Running, Tennis, Padel, etc.) to filter the analysis; tap Analyze with AI to send that type's recent session summary to your OpenCode Go model. Informational only — not medical advice."
        ),
        "activity_sessions": MetricInfoItem(
            title: "Sessions",
            summary: "Number of recorded activities in the selected category.",
            detail: "Each synced Garmin activity counts as one session."
        ),
        "activity_distance": MetricInfoItem(
            title: "Distance",
            summary: "Total GPS distance across the sessions (km).",
            detail: "For court and strength sports this is movement tracked by the watch, not necessarily playing distance."
        ),
        "activity_duration": MetricInfoItem(
            title: "Duration",
            summary: "Total time recorded across the sessions; Average session is the mean per workout.",
            detail: "Shown as hours and minutes; includes warm-up and rest periods recorded by the watch."
        ),
        "activity_calories": MetricInfoItem(
            title: "Active calories",
            summary: "Total calories burned during the sessions (kcal).",
            detail: "Garmin's estimate of energy used by the activity, excluding resting metabolism."
        ),
        "activity_avg_hr": MetricInfoItem(
            title: "Average heart rate",
            summary: "Mean of the per-session average heart rates (bpm).",
            detail: "A higher average usually means a harder aerobic session; compare across similar types and conditions."
        ),
        "activity_pace": MetricInfoItem(
            title: "Average pace",
            summary: "Weighted pace for distance-based sports (running/walking), in minutes per kilometre.",
            detail: "Calculated as total moving time divided by total distance. Not shown for court sports, strength or swimming."
        ),
        "activity_elevation": MetricInfoItem(
            title: "Elevation gain",
            summary: "Total ascent recorded across the sessions (m).",
            detail: "Based on the watch's barometric altimeter or GPS elevation."
        ),
        // MARK: Breathing, oxygen, fitness
        "spo2": MetricInfoItem(
            title: "SpO₂ (blood oxygen)",
            summary: "Estimated blood oxygen saturation from the wrist pulse oximeter (%).",
            detail: "Typically around 95–100% at sea level. Requires Pulse Ox to be enabled on the watch, and Garmin does not record it on every watch/night. This is not a medical-grade measurement."
        ),
        "respiration_avg": MetricInfoItem(
            title: "Respiration",
            summary: "Average breathing rate during waking hours, in breaths per minute (br/min).",
            detail: "Typical resting adult range is about 12–20 br/min. Compare with your own baseline; trends can shift with stress, illness or altitude."
        ),
        "respiration_range": MetricInfoItem(
            title: "Respiration range",
            summary: "Lowest to highest breathing rate recorded during the day (br/min).",
            detail: "Exercise and stress raise it; rest brings it down."
        ),
        "vo2_max": MetricInfoItem(
            title: "VO₂ max",
            summary: "Estimated maximal oxygen uptake, in mL/kg/min — a measure of aerobic fitness.",
            detail: "Higher is generally better for endurance fitness. Garmin updates it mainly on outdoor runs and may not report a value every day; the card falls back to your latest reading."
        ),
        "fitness_age": MetricInfoItem(
            title: "Fitness age",
            summary: "Garmin's estimate of the age your fitness level corresponds to (years).",
            detail: "Based on VO₂ max, resting heart rate and BMI; only reported when enough data exists."
        ),
        // MARK: Training
        "training_readiness": MetricInfoItem(
            title: "Training readiness",
            summary: "Garmin's 0–100 score of how ready you are to train today.",
            detail: "Combines sleep quality and history, HRV status, recovery time, acute training load and stress. Roughly 80+ very ready, 50–79 moderate, below 50 take it easy."
        ),
        "readiness_level": MetricInfoItem(
            title: "Readiness level",
            summary: "Garmin's band for the training readiness score (Prime, High, Moderate, Low, Poor).",
            detail: "It is a shorthand label for the same 0–100 score."
        ),
        "readiness_feedback": MetricInfoItem(
            title: "Readiness feedback",
            summary: "Garmin's short reason for your readiness score.",
            detail: "Examples: 'Good recovery', 'Poor sleep', 'High stress', 'Hard training'."
        ),
        "training_status": MetricInfoItem(
            title: "Training status",
            summary: "How your training is affecting your fitness right now.",
            detail: "Labels include Productive, Maintaining, Peaking, Recovery, Unproductive, Overreaching and Detraining. It compares training load with VO₂ max and HRV trends."
        ),
        "acute_load": MetricInfoItem(
            title: "Acute training load",
            summary: "Short-term training load (roughly the last 7 days), in arbitrary load points.",
            detail: "Higher numbers mean more recent training stress. Compare it with your chronic load."
        ),
        "chronic_load": MetricInfoItem(
            title: "Chronic training load",
            summary: "Longer-term training load (roughly the last 4 weeks), in load points.",
            detail: "Represents your established fitness base. A healthy plan builds acute load gradually on top of it."
        ),
        "acwr": MetricInfoItem(
            title: "Acute:chronic workload ratio (ACWR)",
            summary: "Your recent load divided by your longer-term load, shown as a percentage.",
            detail: "Garmin highlights an 'optimal' zone when acute load is proportionate to your base; big spikes above it raise injury-risk signals. 0.8–1.3 is often considered balanced."
        ),
        "acwr_status": MetricInfoItem(
            title: "ACWR status",
            summary: "Garmin's rating of your workload ratio (Optimal, Low, High, Very High, etc.).",
            detail: "Optimal means you are building load in a sustainable range."
        ),
        // MARK: Body & records
        "weight": MetricInfoItem(
            title: "Weight",
            summary: "Body weight from Garmin Connect weigh-ins (kg).",
            detail: "Recorded by a compatible smart scale or added manually in the Garmin app. Trend over weeks is more useful than day-to-day changes."
        ),
        "bmi": MetricInfoItem(
            title: "BMI",
            summary: "Body mass index from weight and height (kg/m²).",
            detail: "A rough screening number; it does not distinguish muscle from fat. Garmin includes it with scale weigh-ins."
        ),
        "body_fat": MetricInfoItem(
            title: "Body fat",
            summary: "Estimated body-fat percentage from a compatible Garmin scale.",
            detail: "Only available if your scale reports body composition."
        ),
        "personal_records": MetricInfoItem(
            title: "Personal records",
            summary: "Your best recorded performances in Garmin Connect (fastest distances, longest efforts, step streaks).",
            detail: "Times are shown as mm:ss or h:mm:ss; distances and counts are shown in km, m, steps or days."
        ),
        "race_predictions": MetricInfoItem(
            title: "Race predictions",
            summary: "Garmin's predicted finish times for 5K, 10K, half marathon and marathon.",
            detail: "Based on your VO₂ max and training data; a training guide rather than a guarantee."
        ),
        // MARK: Archive / averages
        "avg_sleep": MetricInfoItem(
            title: "Average sleep",
            summary: "Average overnight sleep per night across nights with sleep data in this interval.",
            detail: "Averaged only over recorded nights (not over days without sleep data). Naps are excluded here; see Total sleep for overnight + daytime naps combined."
        ),
        "sleep_total": MetricInfoItem(
            title: "Average total sleep — night + naps",
            summary: "Average daily sleep combining overnight sleep and recorded daytime naps.",
            detail: "Averaged over days with overnight sleep or naps in this interval. Compared with your average daily Garmin Sleep Need; the accumulated total for the whole window is also shown. A shortfall is a guide, not a diagnosis."
        ),
        "sleep_target": MetricInfoItem(
            title: "Daily sleep target",
            summary: "Garmin's average personal Sleep Need per night across the days in this interval.",
            detail: "Sleep Need adjusts with training load, HRV, stress and sleep history. Comparing your average total sleep (night + naps) with this target shows whether you are keeping up day to day."
        ),
        "local_archive": MetricInfoItem(
            title: "Archive",
            summary: "Number of days of health data stored in your server's SQLite archive.",
            detail: "Garmin Vitals keeps all synced history on your Garmin Vitals server; normal Sync never deletes older days."
        ),
        // MARK: Activity detail (map, splits, HR zones, best efforts)
        "activity_max_hr": MetricInfoItem(
            title: "Max heart rate",
            summary: "Highest heart rate recorded during the activity (bpm).",
            detail: "Peaks often happen on the fastest climbs or final sprints."
        ),
        "activity_map": MetricInfoItem(
            title: "Route map",
            summary: "GPS track recorded by your watch, drawn with MapKit.",
            detail: "Fetched from Garmin Connect as an encoded polyline and stored in the archive on your server (only for outdoor activities with GPS). Tap any activity row to open it."
        ),
        "splits": MetricInfoItem(
            title: "Splits & laps",
            summary: "Each recorded lap: distance, time, pace, heart rate, elevation and calories.",
            detail: "Auto laps are usually 1 km or 1 mile; manual lap-button presses create shorter laps. The chart plots speed per lap so faster laps are taller."
        ),
        "hr_zones": MetricInfoItem(
            title: "Heart rate zones",
            summary: "Time spent in each Garmin heart-rate zone during the activity.",
            detail: "Zones come from your Garmin heart-rate zone settings (Z1 recovery → Z5 max). Percentages are the share of time with HR recorded."
        ),
        "best_efforts": MetricInfoItem(
            title: "Best efforts",
            summary: "Fastest continuous 1 km, 5 km, 10 km, half marathon and marathon computed from your recorded running laps.",
            detail: "Each activity's laps are walked as consecutive segments; the excess distance beyond the target is trimmed at the final lap's pace. 'All-time' covers your whole archive; 'Last 90D' only the last 90 days. Requires synced activity splits."
        ),
        // MARK: Activity weather / heat-adjusted pace
        "weather_adjusted_pace": MetricInfoItem(
            title: "Weather-adjusted pace",
            summary: "An estimate of the pace you'd likely have run in comfortable ~12°C 'feels like' conditions.",
            detail: "Uses a simple first-order heat model: about 0.35% slower per °C above 12°C feels-like temperature, capped at 12%. It ignores wind, sun, fitness and acclimation, so treat it as a rough comparison between hot and cool days — not a lab measurement."
        ),
        // MARK: Environment & air quality
        "environment": MetricInfoItem(
            title: "Environment & Air",
            summary: "Outdoor weather, air quality (PM2.5 / AQI) and pollen at your area, from Open-Meteo (free, no API key).",
            detail: "Location is auto-detected from your network (IP-based, city-level, refreshed daily) with your latest activity's GPS as fallback — or choose a city in Settings → Weather & Air Location (or WEATHER_CITY / WEATHER_LAT / WEATHER_LON in .env). Activity conditions use that activity's own GPS start. Correlations against stress, resting HR, HRV and sleep are same-day Pearson r over your own history — exploratory (correlation is not causation) and never medical advice."
        ),
        "temperature": MetricInfoItem(
            title: "Temperature",
            summary: "Outdoor air temperature at your location (°C): daily high / low and mean.",
            detail: "From the Open-Meteo forecast/archive models for the coordinates of your latest activity."
        ),
        "apparent_temp": MetricInfoItem(
            title: "Feels like",
            summary: "Apparent temperature (°C) combining air temperature, humidity, wind and solar radiation.",
            detail: "This is the value used for the heat pace adjustment on runs and walks."
        ),
        "humidity": MetricInfoItem(
            title: "Relative humidity",
            summary: "Mean outdoor relative humidity for the day (%).",
            detail: "High humidity reduces sweat evaporation, making effort feel harder in warm conditions."
        ),
        "wind": MetricInfoItem(
            title: "Wind",
            summary: "Maximum hourly wind speed for the day (km/h).",
            detail: "From Open-Meteo's weather model; a headwind can slow pace noticeably."
        ),
        "precipitation": MetricInfoItem(
            title: "Rain",
            summary: "Total precipitation for the day (mm).",
            detail: "Sum of rain/snow equivalent from Open-Meteo."
        ),
        "us_aqi": MetricInfoItem(
            title: "US Air Quality Index (AQI)",
            summary: "Daily maximum US AQI from Open-Meteo's CAMS air-quality model.",
            detail: "0–50 Good · 51–100 Moderate · 101–150 Unhealthy for sensitive groups · 151–200 Unhealthy · 201–300 Very unhealthy · 301+ Hazardous. Individual sensitivity varies; this is informational context, not medical advice."
        ),
        "pm25": MetricInfoItem(
            title: "PM2.5",
            summary: "Daily mean fine particulate matter (µg/m³) — particles small enough to reach deep into the lungs.",
            detail: "The WHO 24-hour guideline is ≤ 15 µg/m³. Smoke, dust, traffic and industry raise PM2.5. In this app it is also compared with your own stress, resting HR, HRV and sleep as exploratory correlations."
        ),
        "pollen": MetricInfoItem(
            title: "Pollen",
            summary: "Daily pollen index (highest species mean, grains/m³) from Open-Meteo's CAMS Europe model.",
            detail: "Covers grass, birch, alder, olive, mugwort and ragweed. Open-Meteo pollen data is available for Europe only — outside Europe the app shows 'N/A' and uses weather + air quality instead. Informational only; not medical advice."
        )
    ]

    /// Maps display labels used in the Daily Vitals Detail and Current Values
    /// sections to info keys (so labels can stay short without losing help).
    static let labelKeys: [String: String] = [
        "Resting HR": "resting_hr",
        "Min HR": "min_hr",
        "Max HR": "max_hr",
        "HRV status": "hrv_status",
        "HRV last night": "hrv_last_night",
        "HRV weekly avg": "hrv_weekly",
        "HRV 5-min high": "hrv_five_min_high",
        "HRV baseline": "hrv_baseline",
        "HRV feedback": "hrv_feedback",
        "Training readiness": "training_readiness",
        "Readiness level": "readiness_level",
        "Readiness feedback": "readiness_feedback",
        "VO₂ max": "vo2_max",
        "Fitness age": "fitness_age",
        "Training status": "training_status",
        "Acute load": "acute_load",
        "Chronic load": "chronic_load",
        "ACWR": "acwr",
        "ACWR status": "acwr_status",
        "Body Battery": "body_battery",
        "BB high": "body_battery_high",
        "BB low": "body_battery_low",
        "BB charged": "body_battery_charged",
        "BB drained": "body_battery_drained",
        "BB change": "sleep_bb_change",
        "Stress avg": "stress",
        "Stress max": "stress_max",
        "Stress rest": "stress_breakdown",
        "Stress low": "stress_breakdown",
        "Stress medium": "stress_breakdown",
        "Stress high": "stress_breakdown",
        "Stress activity": "stress_breakdown",
        "Steps": "steps",
        "Step goal": "steps_goal",
        "Distance": "distance",
        "Floors up": "floors",
        "Floors down": "floors",
        "Intensity minutes": "intensity_minutes",
        "Calories active": "calories_active",
        "Calories total": "calories_total",
        "Resting calories": "resting_calories",
        "Hydration": "hydration",
        "Sleep score": "sleep_score",
        "Sleep quality": "sleep_quality",
        "Duration": "sleep_duration",
        "Deep": "deep_sleep",
        "Light": "light_sleep",
        "REM": "rem_sleep",
        "Awake": "awake_sleep",
        "Sleep window": "sleep_window",
        "Sleep need": "sleep_need",
        "Sleep target": "sleep_target",
        "Total sleep": "sleep_total",
        "Avg total sleep": "sleep_total",
        "Night sleep": "sleep_duration",
        "Naps": "naps",
        "Nap total": "naps",
        "Nap times": "naps",
        "Avg HR": "sleep_avg_hr",
        "Avg HRV": "sleep_avg_hrv",
        "Avg respiration": "sleep_avg_respiration",
        "Overnight SpO₂": "spo2",
        "SpO₂ avg": "spo2",
        "Respiration avg": "respiration_avg",
        "Respiration range": "respiration_range",
        "Weight": "weight",
        "BMI": "bmi",
        "Body fat": "body_fat",
        "Temp": "temperature",
        "Feels like": "apparent_temp",
        "Humidity": "humidity",
        "Wind": "wind",
        "Rain": "precipitation",
        "US AQI": "us_aqi",
        "PM2.5": "pm25",
        "Pollen": "pollen",
        "Max HR (activity)": "activity_max_hr",
    ]

    static func item(for key: String?) -> MetricInfoItem? {
        guard let key else { return nil }
        return items[key]
    }

    static func key(forLabel label: String) -> String? {
        if let mapped = labelKeys[label] { return mapped }
        return items[label] != nil ? label : nil
    }
}

/// Small info icon that shows the metric explanation in a popover and as a tooltip.
struct MetricInfoButton: View {
    let key: String
    var size: CGFloat = 10
    @State private var showing = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        if let item = MetricHelp.item(for: key) {
            Button {
                hideTask?.cancel()
                showing.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(Color.gvMuted.opacity(0.85))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Show the explanation as soon as the pointer hovers over the icon
            // (clicking still toggles it for accessibility / keyboard users).
            .onHover { hovering in
                hideTask?.cancel()
                if hovering {
                    showing = true
                } else {
                    hideTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(180))
                        guard !Task.isCancelled else { return }
                        showing = false
                    }
                }
            }
            .onDisappear {
                hideTask?.cancel()
                showing = false
            }
            .accessibilityLabel("About \(item.title)")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    Text(item.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvText.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = item.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.gvMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(width: 270, alignment: .leading)
                .background(Color.gvSurface)
                .preferredColorScheme(.dark)
            }
        }
    }
}

/// Convenience label row for the info icon next to a text label in dense grids.
struct MetricInfoLabel: View {
    let label: String
    var infoKey: String? = nil
    var font: Font = .system(size: 9, weight: .bold)

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(font)
            if let key = infoKey ?? MetricHelp.key(forLabel: label) {
                MetricInfoButton(key: key, size: 9)
            }
        }
    }
}
