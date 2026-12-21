/*
 * (C) Copyright 2023 NOAA/NWS/NCEP/EMC
 *
 * This software is licensed under the terms of the Apache Licence Version 2.0
 * which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
 */

#include "ufo/filters/obsfunctions/ObsErrorBoundConventional.h"

#include <algorithm>
#include <cmath>
#include <memory>
#include <set>
#include <string>
#include <vector>

#include "ioda/ObsDataVector.h"
#include "oops/util/IntSetParser.h"
#include "oops/util/Logger.h"
#include "oops/util/missingValues.h"
#include "ufo/filters/ObsFilterData.h"
#include "ufo/filters/Variable.h"
#include "ufo/GeoVaLs.h"
#include "ufo/utils/Constants.h"
#include "ufo/utils/PiecewiseLinearInterpolation.h"
#include "ufo/utils/StringUtils.h"

namespace ufo {

static ObsFunctionMaker<ObsErrorBoundConventional> makerSteps_("ObsErrorBoundConventional");
// -----------------------------------------------------------------------------

ObsErrorBoundConventional::ObsErrorBoundConventional(const eckit::LocalConfiguration & conf)
  : invars_() {
  oops::Log::trace() << "ObsErrorBoundConventional constructor" << std::endl;
  // Check options
  options_.reset(new ObsErrorBoundConventionalParameters());
  options_->deserialize(conf);

  if (options_->obserrBoundMin.value() > options_->obserrBoundMax.value()) {
    throw eckit::BadValue(
      "obserr_bound_min must be less than obserr_bound_max",
      Here());
  }

  const std::string obsvar = options_->obsvar.value();
  invars_ += Variable("ObsErrorData/" + obsvar);

  if (options_->scaleByQsat.value()) {
    invars_ += Variable("MetaData/pressure");
    invars_ += Variable("GeoVaLs/air_pressure");
    invars_ += Variable("GeoVaLs/saturation_water_vapor_mixing_ratio_wrt_moist_air");
  }
}

// -----------------------------------------------------------------------------

ObsErrorBoundConventional::~ObsErrorBoundConventional() {
  oops::Log::trace() << "ObsErrorBoundConventional destructor" << std::endl;
}

// -----------------------------------------------------------------------------

void ObsErrorBoundConventional::compute(const ObsFilterData & in,
                                  ioda::ObsDataVector<float> & out) const {
  oops::Log::trace() << "ObsErrorBoundConventional compute start" << std::endl;
  // Get dimensions
  size_t nlocs = in.nlocs();
  const std::string obsvar = options_->obsvar.value();
  const bool scale_by_qsat = options_->scaleByQsat.value();

  // Get observation error bounds from options
  const float &obserr_bound_max = options_->obserrBoundMax.value();
  const float &obserr_bound_min = options_->obserrBoundMin.value();
  const float &obserr_bound_factor = options_->obserrBoundFactor.value();
  const float missing = util::missingValue<float>();
  std::vector<float> currentObserr(nlocs);
  in.get(Variable("ObsErrorData/" + obsvar), currentObserr);

  if (!scale_by_qsat) {
    for (size_t iloc = 0; iloc < nlocs; ++iloc) {
      out[0][iloc] = obserr_bound_factor *
                     std::clamp(currentObserr[iloc], obserr_bound_min, obserr_bound_max);
    }
    oops::Log::trace() << "ObsErrorBoundConventional compute complete (unscaled)" << std::endl;
    return;
  }
  // specificHumidity case: qsat is a vertical profile, so interpolate it to the obs pressure
  const ufo::GeoVaLs * gvals = in.getGeoVaLs();
  const size_t nlevs = in.nlevs(Variable("GeoVaLs/air_pressure"));

  std::vector<float> ob_pressure(nlocs);
  in.get(Variable("MetaData/pressure"), ob_pressure);

  const double missingDouble = util::missingValue<double>();

  for (size_t iloc = 0; iloc < nlocs; ++iloc) {
    if (ob_pressure[iloc] == missing ||
        !std::isfinite(ob_pressure[iloc]) ||
        ob_pressure[iloc] <= 0.0f) {
      out[0][iloc] = missing;
      continue;
    }

    std::vector<double> pressure_gval(nlevs, 0.0);
    std::vector<double> qsat_profile(nlevs, 0.0);
    std::vector<double> logp_gval(nlevs, 0.0);

    gvals->getAtLocation(pressure_gval, oops::Variable{"air_pressure"}, iloc);
    gvals->getAtLocation(qsat_profile, oops::Variable{
        "saturation_water_vapor_mixing_ratio_wrt_moist_air"}, iloc);

    bool validLocation = true;
    for (size_t ilev = 0; ilev < nlevs; ++ilev) {
      if (pressure_gval[ilev] == missingDouble ||
          qsat_profile[ilev] == missingDouble ||
          !std::isfinite(pressure_gval[ilev]) ||
          !std::isfinite(qsat_profile[ilev]) ||
          pressure_gval[ilev] <= 0.0 ||
          qsat_profile[ilev] < 0.0) {
        validLocation = false;
        break;
      }
      logp_gval[ilev] = std::log(pressure_gval[ilev]);
    }

    if (!validLocation) {
      out[0][iloc] = missing;
      continue;
    }

    const double logp_ob = std::log(static_cast<double>(ob_pressure[iloc]));
    ufo::PiecewiseLinearInterpolation vert_interp_model(logp_gval, qsat_profile);

    const double qsatVal = vert_interp_model(logp_ob);
    if (qsatVal == missingDouble ||
        !std::isfinite(qsatVal) ||
        qsatVal < 0.0) {
      out[0][iloc] = missing;
      continue;
    }

    const float lowerBound = obserr_bound_min * static_cast<float>(qsatVal);
    const float upperBound = obserr_bound_max * static_cast<float>(qsatVal);

    out[0][iloc] = obserr_bound_factor *
      std::clamp(currentObserr[iloc], lowerBound, upperBound);
  }

  oops::Log::trace() << "ObsErrorBoundConventional compute complete (scale_by_qsat)" << std::endl;
}

// -----------------------------------------------------------------------------

const ufo::Variables & ObsErrorBoundConventional::requiredVariables() const {
  return invars_;
}

// -----------------------------------------------------------------------------

}  // namespace ufo
