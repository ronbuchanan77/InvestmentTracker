// The market behind the demo ledger (issue #18): month-end levels shaped on the S&P/TSX Composite and the S&P 500
// (price indices, rounded), the US dollar in Canadian dollars, Canadian bond index returns and typical high-interest
// savings rates, so the demo's balances rise and fall the way a Canadian portfolio did: the 2008–09 crash, the 2011
// euro scare, the 2015 oil slump, late 2018, the 2020 crash and rebound, 2022's stock-and-bond slide, 2024's run and
// the spring 2025 tariff drop. Levels are approximate. Past the end of the table (and before its start) the market is
// simulated from a seeded generator with ordinary long-run returns and volatility.
import Foundation

enum DemoMarket {
    /// The month of the first level in the tables below.
    static let firstMonth = "2006-12"

    /// S&P/TSX Composite, month end, from December 2006.
    static let tsx: [Double] = [
        12908,
        13034, 13045, 13166, 13417, 14057, 13907, 13869, 13660, 14099, 14625, 13689, 13833, // 2007
        13155, 13583, 13350, 13937, 14715, 14467, 13593, 13771, 11753, 9763, 8942, 8988,     // 2008
        8695, 8123, 8720, 9325, 10370, 10375, 10787, 10868, 11395, 10911, 11447, 11746,     // 2009
        11094, 11630, 12038, 12211, 11763, 11294, 11713, 11914, 12369, 12676, 12953, 13443, // 2010
        13552, 14137, 14116, 13945, 13803, 13301, 12946, 12769, 11624, 12252, 12204, 11955, // 2011
        12452, 12644, 12392, 12293, 11513, 11597, 11665, 11949, 12317, 12423, 12239, 12434, // 2012
        12685, 12822, 12750, 12457, 12650, 12129, 12487, 12654, 12787, 13361, 13395, 13622, // 2013
        13695, 14210, 14335, 14652, 14604, 15146, 15331, 15626, 14961, 14613, 14745, 14632, // 2014
        14674, 15234, 14902, 15225, 15014, 14553, 14468, 13859, 13307, 13529, 13470, 13010, // 2015
        12822, 12860, 13494, 13951, 14066, 14065, 14583, 14598, 14726, 14787, 15083, 15288, // 2016
        15386, 15399, 15548, 15586, 15350, 15182, 15144, 15212, 15635, 16026, 16067, 16209, // 2017
        15952, 15443, 15367, 15608, 16062, 16278, 16434, 16263, 16073, 15027, 15198, 14323, // 2018
        15541, 16004, 16102, 16581, 16037, 16382, 16407, 16442, 16659, 16483, 17040, 17063, // 2019
        17318, 16263, 13379, 14781, 15193, 15515, 16169, 16514, 16121, 15580, 17190, 17433, // 2020
        17337, 18060, 18701, 19108, 19731, 20166, 20288, 20583, 20070, 21037, 21126, 21223, // 2021
        21098, 21126, 21890, 20762, 20729, 18861, 19693, 19331, 18444, 19426, 20453, 19385, // 2022
        20767, 20221, 20100, 20636, 19573, 20155, 20627, 20297, 19541, 18873, 20237, 20958, // 2023
        21022, 21364, 22167, 21714, 22269, 21876, 22692, 23347, 24000, 24109, 25648, 24728, // 2024
        25534, 25393, 24918, 24842, 26175, 26857, 27260, 28565, 30023,                      // 2025 (to September)
    ]

    /// S&P 500, month end, from December 2006 (US dollars).
    static let sp500: [Double] = [
        1418,
        1438, 1407, 1421, 1482, 1531, 1503, 1455, 1474, 1527, 1549, 1481, 1468, // 2007
        1379, 1331, 1323, 1386, 1400, 1280, 1267, 1283, 1166, 969, 896, 903,    // 2008
        826, 735, 798, 873, 919, 919, 987, 1021, 1057, 1036, 1096, 1115,        // 2009
        1074, 1104, 1169, 1187, 1089, 1031, 1102, 1049, 1141, 1183, 1181, 1258, // 2010
        1286, 1327, 1326, 1364, 1345, 1321, 1292, 1219, 1131, 1253, 1247, 1258, // 2011
        1312, 1366, 1408, 1398, 1310, 1362, 1379, 1407, 1441, 1412, 1416, 1426, // 2012
        1498, 1515, 1569, 1598, 1631, 1606, 1686, 1633, 1682, 1757, 1806, 1848, // 2013
        1783, 1859, 1872, 1884, 1924, 1960, 1931, 2003, 1972, 2018, 2068, 2059, // 2014
        1995, 2105, 2068, 2086, 2107, 2063, 2104, 1972, 1920, 2079, 2080, 2044, // 2015
        1940, 1932, 2060, 2065, 2097, 2099, 2174, 2171, 2168, 2126, 2199, 2239, // 2016
        2279, 2364, 2363, 2384, 2412, 2423, 2470, 2472, 2519, 2575, 2648, 2674, // 2017
        2824, 2714, 2641, 2648, 2705, 2718, 2816, 2902, 2914, 2712, 2760, 2507, // 2018
        2704, 2784, 2834, 2946, 2752, 2942, 2980, 2926, 2977, 3038, 3141, 3231, // 2019
        3226, 2954, 2585, 2912, 3044, 3100, 3271, 3500, 3363, 3270, 3622, 3756, // 2020
        3714, 3811, 3973, 4181, 4204, 4298, 4395, 4523, 4308, 4605, 4567, 4766, // 2021
        4516, 4374, 4530, 4132, 4132, 3785, 4130, 3955, 3586, 3872, 4080, 3840, // 2022
        4077, 3970, 4109, 4169, 4180, 4450, 4589, 4508, 4288, 4194, 4568, 4770, // 2023
        4846, 5096, 5254, 5036, 5278, 5460, 5522, 5648, 5762, 5705, 6032, 5882, // 2024
        6041, 5955, 5612, 5569, 5912, 6205, 6339, 6460, 6688,                  // 2025 (to September)
    ]

    /// Canadian dollars per US dollar at the end of each year (2025: September), joined in a straight line between.
    static let usdcad: [Int: Double] = [
        2006: 1.165, 2007: 0.99, 2008: 1.22, 2009: 1.05, 2010: 1.00, 2011: 1.02, 2012: 0.99, 2013: 1.06,
        2014: 1.16, 2015: 1.38, 2016: 1.34, 2017: 1.26, 2018: 1.36, 2019: 1.30, 2020: 1.27, 2021: 1.27,
        2022: 1.35, 2023: 1.32, 2024: 1.44, 2025: 1.39,
    ]

    /// Canadian bond index total return for each year.
    static let bonds: [Int: Double] = [
        2007: 0.037, 2008: 0.064, 2009: 0.054, 2010: 0.067, 2011: 0.097, 2012: 0.036, 2013: -0.012, 2014: 0.088,
        2015: 0.035, 2016: 0.017, 2017: 0.025, 2018: 0.014, 2019: 0.069, 2020: 0.087, 2021: -0.025, 2022: -0.117,
        2023: 0.067, 2024: 0.042, 2025: 0.030,
    ]

    /// A typical high-interest savings account's rate for each year, following the Bank of Canada's rate.
    static let savingsRate: [Int: Double] = [
        2006: 0.030, 2007: 0.030, 2008: 0.025, 2009: 0.008, 2010: 0.010, 2011: 0.012, 2012: 0.012, 2013: 0.012,
        2014: 0.012, 2015: 0.011, 2016: 0.010, 2017: 0.011, 2018: 0.016, 2019: 0.018, 2020: 0.008, 2021: 0.003,
        2022: 0.018, 2023: 0.038, 2024: 0.036, 2025: 0.024, 2026: 0.022,
    ]

    /// Dividend yields added to the price indices, and a fund fee taken off, per year.
    static let tsxYield = 0.028, spYield = 0.019, fee = 0.005

    /// One month's returns: Canadian stocks, US stocks in Canadian dollars, bonds and savings. Months the tables
    /// cover use them; the rest are drawn from `rng` (it is advanced either way, so the sequence stays the same).
    struct Month { let canada: Double, us: Double, bonds: Double, cash: Double }

    static func returns(_ month: String, _ rng: inout SplitMix64) -> Month {
        let year = Int(month.prefix(4))!
        let common = rng.normal(), own1 = rng.normal(), own2 = rng.normal()
        let cash = pow(1 + (savingsRate[year] ?? 0.025), 1.0 / 12) - 1
        let bond = bonds[year].map { pow(1 + $0, 1.0 / 12) - 1 } ?? (0.0030 + 0.006 * own1)
        let i = index(month), prev = i - 1
        if prev >= 0, i < tsx.count, i < sp500.count {
            let fxNow = fx(month), fxPrev = fx(Fmt.addMonths(month, -1))
            return Month(canada: tsx[i] / tsx[prev] - 1 + tsxYield / 12,
                         us: (sp500[i] * fxNow) / (sp500[prev] * fxPrev) - 1 + spYield / 12,
                         bonds: bond, cash: cash)
        }
        // Simulated: about 7% a year with typical swings; the two markets mostly move together.
        return Month(canada: 0.0058 + 0.034 * (0.8 * common + 0.6 * own1),
                     us: 0.0062 + 0.036 * (0.8 * common + 0.6 * own2),
                     bonds: bond, cash: cash)
    }

    /// Position of `month` in the level tables (negative before them).
    static func index(_ month: String) -> Int {
        let a = month.split(separator: "-").compactMap { Int($0) }, b = firstMonth.split(separator: "-").compactMap { Int($0) }
        return (a[0] - b[0]) * 12 + (a[1] - b[1])
    }

    /// USD/CAD at a month end, joined in a straight line between year ends; flat outside the table.
    static func fx(_ month: String) -> Double {
        let y = Int(month.prefix(4))!, m = Int(month.suffix(2))!
        let years = usdcad.keys.sorted()
        if y <= years.first! { return usdcad[years.first!]! }
        if y > years.last! { return usdcad[years.last!]! }
        let from = usdcad[y - 1]!, to = usdcad[y]!
        return from + (to - from) * Double(m) / 12
    }
}
