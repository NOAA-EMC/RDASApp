/*
 * RRFS GPS IPW treatment following GSI setuppw.f90.
 * Licensed under the Apache License, Version 2.0.
 */

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#include "eckit/exception/Exceptions.h"
#include "ioda/ObsSpace.h"
#include "ioda/ObsVector.h"
#include "oops/util/missingValues.h"
#include "oops/util/parameters/RequiredParameter.h"
#include "ufo/GeoVaLs.h"
#include "ufo/predictors/PredictorBase.h"
#include "ufo/utils/Constants.h"

namespace ufo {

class GpsIpwParameters : public PredictorParametersBase {
  OOPS_CONCRETE_PARAMETERS(GpsIpwParameters, PredictorParametersBase);
 public:
  oops::RequiredParameter<double> fraction{"max innovation fraction", this};
};

// A static predictor has coefficient one. Re-evaluate it on every nonlinear
// pass, leaving the inner-loop humidity Jacobian to SatTCWV as in GSI.
class GpsIpwCorrection : public PredictorBase {
 public:
  using Parameters_ = GpsIpwParameters;
  GpsIpwCorrection(const Parameters_ &params, const oops::ObsVariables &vars)
    : PredictorBase(params, vars), fraction_(params.fraction.value()) {
    if (vars.size() != 1 || vars[0] != "totalPrecipitableWater" ||
        !(fraction_ > 0 && fraction_ <= 1)) {
      throw eckit::BadParameter("gps_ipw requires only totalPrecipitableWater and "
                                "a max innovation fraction in (0, 1]", Here());
    }
    geovars_ += oops::Variables({oops::Variable{"air_pressure_levels"},
                                oops::Variable{"water_vapor_mixing_ratio_wrt_moist_air"},
                                oops::Variable{"air_pressure_at_surface"},
                                oops::Variable{"virtual_temperature"},
                                oops::Variable{"height_above_mean_sea_level_at_surface"}});
  }

  void compute(const ioda::ObsSpace &obs, const GeoVaLs &gv, const ObsDiagnostics &,
               const ObsBias &, ioda::ObsVector &out) const override;

 private:
  const double fraction_;
};

static PredictorMaker<GpsIpwCorrection> makerGpsIpw_("gps_ipw");

void GpsIpwCorrection::compute(const ioda::ObsSpace &obs, const GeoVaLs &gv,
                               const ObsDiagnostics &, const ObsBias &,
                               ioda::ObsVector &out) const {
  out.zero();
  const size_t n = obs.nlocs();
  if (n == 0) return;
  const oops::Variable humidity{"water_vapor_mixing_ratio_wrt_moist_air"};
  const oops::Variable pressure{"air_pressure_levels"};
  const oops::Variable temperature{"virtual_temperature"};
  const size_t layers = gv.nlevs(humidity);
  if (!layers || gv.nlevs(pressure) != layers + 1 || gv.nlevs(temperature) != layers)
    throw eckit::BadValue("gps_ipw requires layer q, Tv and interface pressure", Here());

  std::vector<float> pw(n), elevation(n), z(n), ps(n), tv(n);
  obs.get_db("ObsValue", "totalPrecipitableWater", pw);
  if (obs.dtype("MetaData", "stationElevation") == ioda::ObsDtype::Integer) {
    std::vector<int> metres(n);
    obs.get_db("MetaData", "stationElevation", metres);
    for (size_t i = 0; i < n; ++i)
      elevation[i] = metres[i] == util::missingValue<int>() ?
                     util::missingValue<float>() : static_cast<float>(metres[i]);
  } else {
    obs.get_db("MetaData", "stationElevation", elevation);
  }
  gv.get(z, oops::Variable{"height_above_mean_sea_level_at_surface"});
  gv.get(ps, oops::Variable{"air_pressure_at_surface"});
  gv.getAtLevel(tv, temperature, layers - 1);

  // PredictorBase does not receive H(x). Reproduce SatTCWV's top-down
  // integration, including its use of surface pressure in the bottom layer.
  std::vector<float> q(layers), p(layers + 1);
  const auto valid = [](float x) {
    return std::isfinite(x) && x != util::missingValue<float>();
  };
  for (size_t i = 0; i < n; ++i) {
    if (!valid(pw[i]) || !valid(elevation[i])) continue;  // screened by Domain Check
    gv.getAtLocation(q, humidity, i);
    gv.getAtLocation(p, pressure, i);
    if (!valid(z[i]) || !valid(ps[i]) || ps[i] <= 0 || !valid(tv[i]) || tv[i] <= 0 ||
        !std::all_of(q.begin(), q.end(), valid) || !std::all_of(p.begin(), p.end(), valid))
      continue;  // e.g. locations outside the regional domain
    double column = (ps[i] - p[layers - 1]) * q.back() / Constants::grav;
    for (size_t k = 0; k + 1 < layers; ++k)
      column += (p[k+1] - p[k]) * q[k] / Constants::grav;
    if (!std::isfinite(column) || column < 0) continue;

    // ps is already in Pa. GSI multiplies its kPa interface pressure by 1000.
    const double dz = z[i] - elevation[i];
    const double adjustment = dz * ps[i] * q.back() / (Constants::rd * tv[i]);
    const double raw = pw[i] - column;
    const double limit = fraction_ * column;
    // UFO adds this predictor to H(x), hence O - (H + bias) = capped innovation.
    out[i] = raw - std::clamp(raw - adjustment, -limit, limit);
  }
}

}  // namespace ufo
