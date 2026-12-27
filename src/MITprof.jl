module MITprof

using Dates, MeshArrays, NCDatasets, OrderedCollections, Glob, DataFrames, CSV
import Dataverse

import ArgoData.ProfileNative
import ArgoData.ProfileStandard
import ArgoData.MITprofStandard
import ArgoData.ArgoTools
import ArgoData.GriddedFields
import ArgoData.GDAC
import ArgoData.thisversion
import ArgoData: DATE_UNITS, DATE_CALENDAR, DATE_LONG_NAME, DATENUM_OFFSET, datenum2datetime
import ArgoData: datetime2days, toDateTime

default_path=joinpath(tempdir(),"Argo_MITprof_tmp")
#default_path=joinpath(pwd(),"data","MITprof_2023_Argo_aux")

## downloading MITprof files

function download(; DOI="doi:10.7910/DVN/7HLV09", ids=[], path=default_path)
    lst=Dataverse.file_list(DOI)
    !isdir(path) ? mkdir(path) : nothing
    files=String[]
    for ii in (isempty(ids) ? [1:nf] : ids)
        fil=lst.filename[ii]
        Dataverse.file_download(lst,fil,path)
        push!(files,joinpath(path,fil))
    end
    files
end

## writing MITprof files

"""
    MITprof.write(meta,profiles,profiles_std;path="")

Create an MITprof file from meta data + profiles during `MITprof.format`.

```
MITprof.write(meta,profiles,profiles_std)
```
"""
function write(meta::Dict,profiles::Array,profiles_std::Array;path="")

    isempty(path) ? p=tempdir() : p=path
    fil=joinpath(p,meta["fileOut"])

    z=Float64.(meta["depthLevels"])
    k=findall((z.>=meta["depthRange"][1]) .& (z.<=meta["depthRange"][2]))

    iPROF = length(profiles[:])
    iDEPTH = length(k)
    
    ##

    NCDataset(fil,"c") do ds
        defDim(ds,"iPROF",iPROF)
        defDim(ds,"iDEPTH",iDEPTH)
        ds.attrib["title"] = "MITprof file created by ArgoData.jl (v$(thisversion))"
    end

    ##

    NCDataset(fil,"a") do ds
      defVar(ds,"prof_depth",z[k],("iDEPTH",),
            attrib = OrderedDict(
         "units" => "m",
         "_FillValue" => -9999.,
         "long_name" => "Depth"
      ))
    end
    
    ##

    ID=parse(Int,split(basename(fil),'_')[1])
    NCDataset(fil,"a") do ds
        defVar(ds,"prof_ID",fill(ID,iPROF),("iPROF",),
            attrib = OrderedDict(
        "long_name" => "wmo number"
        ))
    end

    ##
    
    data1 = Array{Union{Missing, Float64}, 1}(undef, iPROF)
    
    ##
    
    [data1[i]=profiles[i].lon[1] for i in 1:iPROF]
    ncwrite_1d(data1,fil,"prof_lon","Longitude (degree East)","degrees_east")

    [data1[i]=profiles[i].lat[1] for i in 1:iPROF]
    ncwrite_1d(data1,fil,"prof_lat","Latitude (degree North)","degrees_north")

    [data1[i]=(ismissing(profiles[i].date) ? missing : datetime2days(profiles[i].date)) for i in 1:iPROF]
    ncwrite_1d(data1,fil,"prof_date",DATE_LONG_NAME,DATE_UNITS,calendar=DATE_CALENDAR)
    
    [data1[i]=profiles[i].ymd[1] for i in 1:iPROF]
    ncwrite_1d(data1,fil,"prof_YYYYMMDD","year (4 digits), month (2 digits), day (2 digits)","1")

    [data1[i]=profiles[i].hms[1] for i in 1:iPROF]
    ncwrite_1d(data1,fil,"prof_HHMMSS","hour (2 digits), minute (2 digits), second (2 digits)","1")

# 	double prof_basin(iPROF) ;
# 	double prof_point(iPROF) ;

    ##

    data = Array{Union{Missing, Float64}, 2}(undef, iPROF, iDEPTH)
    
    ##
    
    [data[i,:].=profiles_std[i].T[k] for i in 1:iPROF]
    ncwrite_2d(data,fil,"prof_T","Temperature","degree_Celsius")

    [data[i,:].=profiles_std[i].Tweight[k] for i in 1:iPROF]
    ncwrite_2d(data,fil,"prof_Tweight","Temperature least-square weight","K-2")

    [data[i,:].=profiles_std[i].Testim[k] for i in 1:iPROF]
    ncwrite_2d(data,fil,"prof_Testim","Potential temperature atlas (monthly clim.)","degree_Celsius")

# 	double prof_Terr(iPROF, iDEPTH) ;
# 	double prof_Tflag(iPROF, iDEPTH) ;

    ##

    [data[i,:].=profiles_std[i].S[k] for i in 1:iPROF]
    ncwrite_2d(data,fil,"prof_S","Salinity","1")

    [data[i,:].=profiles_std[i].Sweight[k] for i in 1:iPROF]
    ncwrite_2d(data,fil,"prof_Sweight","Salinity least-square weight","1")

    [data[i,:].=profiles_std[i].Sestim[k] for i in 1:iPROF]
    ncwrite_2d(data,fil,"prof_Sestim","Salinity atlas (monthly clim.)","1")

# 	double prof_Serr(iPROF, iDEPTH) ;
# 	double prof_Sflag(iPROF, iDEPTH) ;

    add_cf_attributes!(fil,temperature=temperature_of(meta),
        method=(temperature_of(meta)==:potential ? potential_temperature_method : nothing))
end

##

"""
    write(fil::String,mp::MITprofStandard)

Create an MITprof file from an MITprofStandard input.  
"""
write(fil::String,mp::MITprofStandard) = write(fil,[mp])

# CF attributes added to variables of MITprof files (names as in the files). `units` and values are not touched.
# - lon, lat, date, depth are the coordinates of the data variables (`coordinates` attribute below)
# - `standard_name` only where it is unambiguous ; `Sestim` and the weights have none
const cf_coordinates="prof_date prof_lat prof_lon prof_depth"
const cf_attributes=OrderedDict(
    "prof_lon"  => OrderedDict("standard_name"=>"longitude"),
    "prof_lat"  => OrderedDict("standard_name"=>"latitude"),
    "prof_date" => OrderedDict("standard_name"=>"time"),
    "prof_depth"=> OrderedDict("standard_name"=>"depth","positive"=>"down"),
    "prof_T"    => OrderedDict("coordinates"=>cf_coordinates),  #standard_name depends on the data, see `add_cf_attributes!`
    "prof_S"    => OrderedDict("standard_name"=>"sea_water_practical_salinity","coordinates"=>cf_coordinates),
    "prof_Testim"   => OrderedDict("coordinates"=>cf_coordinates),
    "prof_Sestim"   => OrderedDict("coordinates"=>cf_coordinates),
    "prof_Tweight"  => OrderedDict("coordinates"=>cf_coordinates),
    "prof_Sweight"  => OrderedDict("coordinates"=>cf_coordinates),
)

"How `MITprof.format` gets potential temperature from in situ temperature (see `ArgoTools.prof_TtoΘ!`)"
const potential_temperature_method="UNESCO 1983 sw_ptmp, constant salinity of 35, pressure from depth"

const temperature_types=Dict(:potential=>"potential",:insitu=>"in situ")
const temperature_names=Dict(   # standard_name, long_name of `prof_T`
    :potential=>("sea_water_potential_temperature","Potential temperature"),
    :insitu=>("sea_water_temperature","In situ temperature"))

"""
    add_cf_attributes!(fil; temperature=:potential, method=nothing)

Add CF attributes (`standard_name`, `positive`, `coordinates`) to the variables of an 
existing MITprof file, in place. Values and `units` are not changed, and variables that are 
not in the file are skipped. Can be called repeatedly. `MITprof.format` and `MITprof.write` call it.

- `prof_T` is **potential temperature** by default (`MITprof.format` converts in situ temperature
  unless `meta["TPOTfromTINSITU"]=false`). Use `temperature=:insitu` for files made without that
  conversion, or `temperature=:unknown` to leave `prof_T` unlabeled. Unless `:unknown`, 
  the global attribute `temperature_type` (`"potential"` or `"in situ"`) is set, and 
  `potential_temperature_method` if `method` is given.
- `prof_Testim`, the atlas, is potential temperature whatever `prof_T` is.

The global attributes `Conventions` and `featureType` are not set, since the file layout was not checked
against the CF rules for profile data.
"""
function add_cf_attributes!(fil::String; temperature=:potential, method=nothing)
    temperature in (:potential,:insitu,:unknown) || error("`temperature` should be :potential, :insitu or :unknown")
    NCDataset(fil,"a") do ds
        for (nam,attribs) in cf_attributes
            haskey(ds,nam) || continue
            v=ds[nam].var
            for (k,x) in attribs
                v.attrib[k]=x
            end
        end
        if haskey(ds,"prof_Testim")  #the atlas is potential temperature
            v=ds["prof_Testim"].var
            v.attrib["standard_name"]=temperature_names[:potential][1]
            v.attrib["long_name"]="Potential temperature atlas (monthly clim.)"
        end
        if temperature!=:unknown && haskey(ds,"prof_T")
            (sn,ln)=temperature_names[temperature]
            v=ds["prof_T"].var
            v.attrib["standard_name"]=sn
            v.attrib["long_name"]=ln
            ds.attrib["temperature_type"]=temperature_types[temperature]
            if temperature==:potential && !isnothing(method)
                ds.attrib["potential_temperature_method"]=method
            end
        end
    end
    fil
end

# temperature type from the metadata of `MITprof.format`
temperature_of(meta)=haskey(meta,"TPOTfromTINSITU") ? (meta["TPOTfromTINSITU"] ? :potential : :insitu) : :unknown

# temperature type recorded in the input files of `MITprof.write` ; `:unknown` unless all of them have the same record
function recorded_temperature(mps)
    recs=map(mps) do mp
        f=mp.filename
        (isa(f,AbstractString)&&isfile(f)) || return nothing
        try
            NCDataset(f) do ds
                haskey(ds.attrib,"temperature_type") ?
                    (ds.attrib["temperature_type"],haskey(ds.attrib,"potential_temperature_method") ? ds.attrib["potential_temperature_method"] : nothing) : nothing
            end
        catch
            nothing
        end
    end
    (any(isnothing,recs)||length(unique(recs))!=1) && return (:unknown,nothing)
    t=recs[1][1]
    (t=="potential" ? :potential : t=="in situ" ? :insitu : :unknown, recs[1][2])
end

# name, dimensions, long_name, units of the variables written by `write(fil,mps)`
# (explicit, so that eager arrays and lazy `CFVariable`s are both accepted as input)
const write_variables=(
    (:lon,  "prof_lon",    ("iPROF",),         "Longitude (degree East)", "degrees_east"),
    (:lat,  "prof_lat",    ("iPROF",),         "Latitude (degree North)", "degrees_north"),
    (:date, "prof_date",   ("iPROF",),         DATE_LONG_NAME,            DATE_UNITS),
    (:depth,"prof_depth",  ("iDEPTH",),        "Depth",                   "m"),
    (:ID,   "prof_ID",     ("iPROF",),         "wmo number",              nothing),
    (:ymd,  "prof_YYYYMMDD",("iPROF",),        "year (4 digits), month (2 digits), day (2 digits)","1"),
    (:hms,  "prof_HHMMSS", ("iPROF",),         "hour (2 digits), minute (2 digits), second (2 digits)","1"),
    (:T,    "prof_T",      ("iPROF","iDEPTH"), "Temperature",             "degree_Celsius"),
    (:Te,   "prof_Testim", ("iPROF","iDEPTH"), "Potential temperature atlas (monthly clim.)","degree_Celsius"),
    (:Tw,   "prof_Tweight",("iPROF","iDEPTH"), "Temperature least-square weight","K-2"),
    (:S,    "prof_S",      ("iPROF","iDEPTH"), "Salinity",                "1"),
    (:Se,   "prof_Sestim", ("iPROF","iDEPTH"), "Salinity atlas (monthly clim.)","1"),
    (:Sw,   "prof_Sweight",("iPROF","iDEPTH"), "Salinity least-square weight","1"),
)

"""
    write(fil::String,mps::Vector{MITprofStandard})

Create an MITprof file from a vector of MITprofStandard inputs.  

The inputs can be eager (`MITprofStandard(file)`) or lazy (`MITprofStandard(file,lazy=true)`).
The `prof_date` of the output file is always in days since 2000-01-01 (see `DATE_UNITS`) ; 
inputs holding `DateTime`s or `datenum`s (e.g. from files with empty `units`) are converted.
`prof_YYYYMMDD` and `prof_HHMMSS` are computed from the dates, and `prof_ID` is the `ID` field.
Whether `prof_T` is potential or in situ temperature is copied from the global attribute `temperature_type`
of the input files ; if they have none (older files, or no file on disk) then `prof_T` is not labeled.
"""
function write(fil::String,mps::Vector{MITprofStandard})

    nps=cumsum([size(mps[i].T,1) for i in 1:length(mps)])

    iPROF = nps[end]
    iDEPTH = size(mps[1].T,2)

    #depth levels are shared by all profiles (no `iPROF` dimension) so they are written once
    depth=write_values(:depth,mps[1].depth)
    length(depth)==iDEPTH || error("`depth` and `T` of the input have different numbers of levels")
    for mp in mps[2:end]
        isequal(write_values(:depth,mp.depth),depth) || error("inputs to `MITprof.write` have different depth levels")
    end

    (ttype,tmethod)=recorded_temperature(mps)  #before the output file is created, in case it is an input file

    NCDataset(fil,"c") do ds
        defDim(ds,"iPROF",iPROF)
        defDim(ds,"iDEPTH",iDEPTH)
        ds.attrib["title"] = "MITprof file created by ArgoData.jl (v$(thisversion))"

        for (field,nam,dims,long_name,units) in write_variables
            if field==:ID  #integer, as in `MITprof.format` (no units, no fill value)
                v=defVar(ds,nam,Int,dims,attrib=OrderedDict("long_name" => long_name))
            else
                attrib = OrderedDict("units" => units, "_FillValue" => -9999., "long_name" => long_name)
                field==:date ? attrib["calendar"]=DATE_CALENDAR : nothing
                v=defVar(ds,nam,Float64,dims,attrib=attrib)
            end
            if field==:depth
                v.var[:]=depth
            else
                source=(field in (:ymd,:hms) ? :date : field)  #YYYYMMDD and HHMMSS are derived from `date`
                for ii in 1:length(mps)
                    jj=(ii==1 ? (1:nps[1]) : (nps[ii-1]+1:nps[ii]))
                    x=write_values(field,getfield(mps[ii],source))
                    length(dims)==1 ? (v.var[jj]=x) : (v.var[jj,:]=x)
                end
            end
        end
    end

    add_cf_attributes!(fil,temperature=ttype,method=tmethod)
end

# values of a `MITprofStandard` field as plain `Float64` (missing -> fill value), whatever the input type
function write_values(field::Symbol,var)
    x=(ndims(var)==1 ? var[:] : var[:,:])
    if field==:ID  #wmo numbers, possibly as strings
        return [isa(i,AbstractString) ? parse(Int,i) : Int(i) for i in x]
    elseif field in (:date,:ymd,:hms)
        x=toDateTime(x)  #DateTime, or datenum (older files) -> DateTime
        if field==:date
            x=[ismissing(t) ? missing : datetime2days(t) for t in x]
        elseif field==:ymd  #as in `ArgoTools.GetOneProfile` (0 if the date is missing)
            x=[ismissing(t) ? 0.0 : Dates.year(t)*1e4+Dates.month(t)*1e2+Dates.day(t) for t in x]
        else
            x=[ismissing(t) ? 0.0 : Dates.hour(t)*1e4+Dates.minute(t)*1e2+Dates.second(t) for t in x]
        end
    end
    Float64.(coalesce.(x,-9999.))
end

##

function ncread(f::String,v::String)
    Dataset(f,"r") do ds
        ds[v][:]
    end
end

"""
    convert_prof_date!(fil; force=false)

Update `prof_date` of an existing MITprof file, in place, to the current convention
(days since 2000-01-01 with CF `units` and `calendar`). Files from MATLAB or from older
versions of ArgoData store a `datenum` (day 1.0 is 0000-01-01, `units` empty) ; 
in that case the numbers are rewritten (`datenum - $(Int(DATENUM_OFFSET))`) and 
the old placeholder `0.0` for a missing date becomes missing.

Before writing, `prof_date` (read as a `datenum`) is compared with `prof_YYYYMMDD`
from the same file. The file is modified only if all profiles agree, unless `force=true`.

Returns `:converted`, `:already` (current convention, not modified), `:mismatch` (not modified),
or `:no_check` (no `prof_YYYYMMDD` to check against ; not modified unless `force=true`).
Make a copy of precious files first.
"""
function convert_prof_date!(fil::String; force=false)
    NCDataset(fil,"a") do ds
        v=ds["prof_date"].var
        get(v.attrib,"units","")==DATE_UNITS && return :already
        d=v[:]
        if haskey(ds,"prof_YYYYMMDD")
            y=ds["prof_YYYYMMDD"].var[:]
            offsets=Set{Int}()
            for i in eachindex(d)
                (ismissing(d[i])||ismissing(y[i])||d[i]==0||y[i]==0) && continue
                push!(offsets,Dates.value(Date(datenum2datetime(d[i]))-Date(string(Int(y[i])),dateformat"yyyymmdd")))
            end
            offsets==Set([0]) || force || return :mismatch
        else
            force || return :no_check
        end
        v[:]=[(ismissing(x)||x==0) ? missing : x-DATENUM_OFFSET for x in d]
        v.attrib["units"]=DATE_UNITS
        v.attrib["calendar"]=DATE_CALENDAR
        v.attrib["long_name"]=DATE_LONG_NAME
        return :converted
    end
end

function ncwrite_2d(data,fil,name,long_name,units)
    NCDataset(fil,"a") do ds
      defVar(ds,name,data,("iPROF","iDEPTH"),
            attrib = OrderedDict(
         "units" => units,
         "_FillValue" => -9999.,
         "long_name" => long_name
      ))
    end
end

function ncwrite_1d(data,fil,name,long_name,units; calendar=nothing)
    NCDataset(fil,"a") do ds
        attrib = OrderedDict(
        "units" => units,
        "_FillValue" => -9999.,
        "long_name" => long_name
        )
        isnothing(calendar) ? nothing : attrib["calendar"]=calendar
        defVar(ds,name,data,("iPROF",),attrib=attrib)
    end
end

##

"""
    format(gridded_fields,input_file)

From Argo file name as input : read input file content, process into the MITprof format, and write to MITprof file.

```
MITprof.format(gridded_fields,input_file)
```
"""
function format(gridded_fields,input_file)
    output_file=input_file[1:end-8]*"_MITprof.nc"
    meta=ArgoTools.meta(input_file,output_file)
    format(meta,gridded_fields,input_file,output_file)    
end

"""
    format(meta,gridded_fields,input_file,output_file="")

From Argo file name as input : read input file content, process into the MITprof format, and write to MITprof file.

```
MITprof.format(meta,gridded_fields,input_file)
```
"""
function format(meta,gridded_fields,input_file,output_file="")
    (; Γ, msk, T, S, σT, σS) = gridded_fields
    z_std = meta["z_std"]

    isempty(output_file) ? output_file=joinpath(tempdir(),"MITprof_"*input_file) : nothing

    argo_data=Dataset(input_file)
    haskey(argo_data.dim,"N_PROF") ? np=argo_data.dim["N_PROF"] : np=NaN
    
    nz=length(z_std)

    profiles=Array{ProfileNative,1}(undef,np)
    profiles_std=Array{ProfileStandard,1}(undef,np)
    
    prof_σT=Array{Union{Missing, Float64},1}(missing,50)
    prof_σS=Array{Union{Missing, Float64},1}(missing,50)
    tmp0=Array{Union{Missing, Float64},1}(missing,50)
    tmp1=Array{Union{Missing, Float64},1}(missing,50)

    for m in 1:np
        #println(m)
    
        prof=ArgoTools.GetOneProfile(argo_data,m)
        prof_std=ProfileStandard(nz)
    
        ArgoTools.prof_convert!(prof,meta)
        ArgoTools.prof_interp!(prof,prof_std,meta)
    
        ArgoTools.prof_test_set1!(prof,prof_std,meta)

        ##

        prof_σT.=missing
        prof_σS.=missing
        tmp0.=missing
        tmp1.=missing    
    
        if prof.lat[1]>-89.99

        (f,i,j,w)=InterpolationFactors(Γ,prof.lon[1],prof.lat[1])
        📚=(f=f,i=i,j=j,w=w)
    
        GriddedFields.interp_h(σT,📚.f,📚.i,📚.j,📚.w,prof_σT)
        GriddedFields.interp_h(σS,📚.f,📚.i,📚.j,📚.w,prof_σS)
    
        if sum( (!isnan).(prof_σT) )>0
            tmp_σT=ArgoTools.interp_z(-Γ.RC,prof_σT,z_std)
            tmp_σS=ArgoTools.interp_z(-Γ.RC,prof_σS,z_std)
        
            #3. combine instrumental and representation error
            prof_std.Tweight.=1 ./(tmp_σT.^2 .+ prof_std.T_ERR.^2)
            prof_std.Sweight.=1 ./(tmp_σS.^2 .+ prof_std.S_ERR.^2)
        else
            prof_std.Tweight.=0.0
            prof_std.Sweight.=0.0
        end
    
        ##
        
        if sum( (!isnan).(prof_σT) )>0 && !ismissing(prof.date)
            (fac0,fac1,rec0,rec1)=GriddedFields.monthly_climatology_factors(prof.date)

            GriddedFields.interp_h(T[rec0],📚.f,📚.i,📚.j,📚.w,tmp0)
            GriddedFields.interp_h(T[rec1],📚.f,📚.i,📚.j,📚.w,tmp1)
            prof_std.Testim.=ArgoTools.interp_z(-Γ.RC,fac0*tmp0+fac1*tmp1,z_std)
    
            GriddedFields.interp_h(S[rec0],📚.f,📚.i,📚.j,📚.w,tmp0)
            GriddedFields.interp_h(S[rec1],📚.f,📚.i,📚.j,📚.w,tmp1)
            prof_std.Sestim.=ArgoTools.interp_z(-Γ.RC,fac0*tmp0+fac1*tmp1,z_std)
        else
            prof_std.Testim.=missing
            prof_std.Sestim.=missing
        end

        end #if prof.lat[1]>-89.99
    
        #

        ArgoTools.prof_test_set2!(prof_std,meta)

        #
    
        profiles[m]=prof
        profiles_std[m]=prof_std
    end

    MITprof.write(meta,profiles,profiles_std)
end

"""
    format_loop(II)

Loop over files and call `format`.

```
gridded_fields=GriddedFields.load()
fil=joinpath(tempdir(),"Argo_MITprof_files","input","Argo_float_files.csv")
files_list=GDAC.files_list(fil)
MITprof.format_loop(gridded_fields,files_list,1:10)
```   
"""
function format_loop(gridded_fields,files_list,II; overwrite=false, verbose=true)

    pth0=joinpath(tempdir(),"Argo_MITprof_files")
    pth1=joinpath(pth0,"input")
    pth2=joinpath(pth0,"MITprof")

    fil=joinpath(pth1,"ar_greylist.txt")
    isfile(fil) ? greylist=GDAC.grey_list(fil) : greylist=""
    stat=zeros(size(files_list,1))
    for i in II
#       verbose ? println(i) : nothing

        wmo=string(files_list[i,:wmo])
        input_file=joinpath(pth1,files_list[i,:folder],wmo,wmo*"_prof.nc")
        output_file=joinpath(pth2,wmo*"_MITprof.nc")

        meta=ArgoTools.meta(input_file,output_file)
        meta["greylist"]=greylist

      if (!overwrite)&&isfile(output_file)
        verbose ? println("already done = $(output_file)") : nothing
        stat[i]=2
      else
        verbose ? println("starting $(output_file)") : nothing
        if isfile(input_file)
            ds=Dataset(input_file)
            if haskey(ds,"PSAL")*haskey(ds,"TEMP")
                output_file=MITprof.format(meta,gridded_fields,input_file,output_file)
                stat[i]=1
                verbose ? println("✔ $(wmo)") : nothing
            else
                verbose ? println(output_file[1:end-3]) : nothing
                io = open(output_file[1:end-3]*".txt", "w")
                Base.write(io, "Skipped file $(wmo) <- missing PSAL or TEMP\n")
                close(io)
                stat[i]=-1
                verbose ? println("... skipping $(wmo)") : nothing
            end

        else
            io = open(output_file[1:end-3]*".txt", "w")
            Base.write(io, "Skipped file $(wmo) <- no input file\n")
            close(io)
            stat[i]=-2
            verbose ? println("... skipping $(wmo)") : nothing
        end
      end
    end
    stat
end

end

