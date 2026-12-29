
using ArgoData, Test, Suppressor
import MeshArrays, Climatology, Dates, CairoMakie, NCDatasets

ENV["DATADEPS_ALWAYS_ACCEPT"]=true
clim_path=Climatology.MITPROFclim_download()

run_argopy=true
#Sys.ARCH==:aarch64 ? run_argopy=false : nothing

if run_argopy
  using PythonCall, CondaPkg
  @testset "argopy" begin
    @suppress ArgoData.conda(:argopy)
    println(CondaPkg.status())
    argopy=ArgoData.pyimport("argopy")
    println(argopy.status())

    ds_fetcher=argopy.DataFetcher().float(pylist([6902746, 6902747, 6902757, 6902766]))
    ds_points = ds_fetcher.to_xarray()
    ds_profiles = ds_points.argo.point2profile()

    @test true
  end
end

@testset "ArgoData.jl" begin

    files_list=GDAC.files_list()
    GDAC.download_file(files_list[10000,:])

    ftp="ftp://ftp.ifremer.fr/ifremer/argo/dac/"
    fil=GDAC.download_file(files_list[10000,:],"meta",ftp)

    @test isfile(fil)

    tmp=GDAC.grey_list()
    @test isa(tmp,GDAC.DataFrame)

    gridded_fields=GriddedFields.load()
    input_file=GDAC.download_file("aoml",13857)

    output_file=joinpath(dirname(input_file),"13857_MITprof.nc")
    isfile(output_file) ? rm(output_file) : nothing
    output_file=MITprof.format(gridded_fields,input_file)

    @test isfile(output_file)
	
    mp=MITprofStandard(output_file,lazy=true)
    MITprof.write(tempname()*".nc",mp)
    mp=MITprofStandard(output_file,lazy=false)
    MITprof.write(tempname()*".nc",[mp,mp])
    show(mp)

    @test isa(mp,MITprofStandard)

    #BEGIN float inventory tests
    @testset "GDAC.float_inventory (offline index fixtures)" begin
        dir=mktempdir()
        hdr="# Title : test index\n# Date of update : 20261228120000\n"
        f_prof=joinpath(dir,"prof.txt")
        write(f_prof,hdr*"file,date,latitude,longitude,ocean,profiler_type,institution,date_update\n"*
            "meds/4902749/profiles/R4902749_001.nc,20200101000000,50.1,-140.2,P,846,ME,20200102000000\n"*
            "aoml/13857/profiles/R13857_001.nc,19970729200300,0.267,-16.032,A,845,AO,20181011202855\n"*
            "aoml/13857/profiles/R13857_002.nc,19970809192112,0.072,-17.659,A,845,AO,20181011202855\n"*
            "aoml/2900/profiles/R2900_001.nc,20000101000000,0.0,0.0,A,845,AO,20000102000000\n"*
            "meds/4902749/profiles/R4902749_002.nc,,50.2,-140.3,P,846,ME,20200103000000\n"*
            "meds/4902749/profiles/R4902749_003.nc,20200301123000,50.3,-140.4,P,846,ME,20200302000000\n"*
            "aoml/2900/profiles/R2900_002.nc,99999999999999,0.0,0.0,A,845,AO,20000103000000\n")
        f_sprof=joinpath(dir,"sprof.txt")
        write(f_sprof,hdr*"file,date,latitude,longitude,ocean,profiler_type,institution,parameters,parameter_data_mode,date_update\n"*
            "meds/4902749/profiles/SD4902749_001.nc,20200101000000,50.1,-140.2,P,846,ME,PRES TEMP PSAL DOXY,DDDD,20200102000000\n"*
            "meds/4902749/profiles/SD4902749_002.nc,20200301123000,50.3,-140.4,P,846,ME,PRES TEMP PSAL CHLA,DDDD,20200302000000\n")
        f_bprof=joinpath(dir,"bprof.txt")
        write(f_bprof,hdr*"file,date,latitude,longitude,ocean,profiler_type,institution,parameters,parameter_data_mode,date_update\n"*
            "bodc/1901234/profiles/BR1901234_001.nc,20100101000000,40.0,-30.0,A,846,BO,PRES NITRATE,RR,20100102000000\n"*
            "meds/4902749/profiles/BD4902749_001.nc,20200101000000,50.1,-140.2,P,846,ME,PRES DOXY,DDD,20200102000000\n"*
            "meds/4902749/profiles/BD4902749_002.nc,20200301123000,50.3,-140.4,P,846,ME,PRES NITRATE,DDD,20200302000000\n")

        # comments and header are not data; folder and wmo come from the path
        @test GDAC.index_floats(f_prof)==Set([("meds","4902749"),("aoml","13857"),("aoml","2900")])
        @test GDAC.index_floats(f_bprof)==Set([("bodc","1901234"),("meds","4902749")])

        f_csv=joinpath(dir,"inventory.csv")
        df=GDAC.float_inventory(f_prof,f_sprof,f_bprof;csv_file=f_csv)
        @test names(df)==["folder","wmo","prof","sprof","bprof"]
        @test eltype(df.folder)==String && eltype(df.wmo)==String
        @test eltype(df.prof)==Bool && eltype(df.sprof)==Bool && eltype(df.bprof)==Bool

        # union of the three indexes, sorted by folder then numerically by wmo
        @test df.folder==["aoml","aoml","bodc","meds"]
        @test df.wmo==["2900","13857","1901234","4902749"]
        @test df.prof==[true,true,false,true]
        @test df.sprof==[false,false,false,true]
        @test df.bprof==[false,false,true,true]

        # deterministic : same table when called again
        @test GDAC.float_inventory(f_prof,f_sprof,f_bprof)==df

        # csv round trip (wmo must be read as String)
        df2=GDAC.CSV.read(f_csv,GDAC.DataFrame;types=Dict(:wmo=>String))
        @test df2.folder==df.folder && df2.wmo==df.wmo
        @test df2.prof==df.prof && df2.sprof==df.sprof && df2.bprof==df.bprof

        # details=false keeps exactly the five columns
        @test names(df)==["folder","wmo","prof","sprof","bprof"]

        # details=true : counts, date range (core index), parameter lists
        f_csv2=joinpath(dir,"inventory_details.csv")
        dd=GDAC.float_inventory(f_prof,f_sprof,f_bprof;csv_file=f_csv2,details=true)
        @test names(dd)==["folder","wmo","prof","sprof","bprof","nprof","nsprof","nbprof",
                          "date_min","date_max","sprof_params","bprof_params"]
        @test dd[:,1:5]==df
        @test dd.nprof==[2,2,0,3] && dd.nsprof==[0,0,0,2] && dd.nbprof==[0,0,1,2]
        # empty and implausible dates count in nprof but are ignored in the range
        @test dd.date_min[1]==Dates.DateTime(2000,1,1) && dd.date_max[1]==Dates.DateTime(2000,1,1)
        @test dd.date_min[2]==Dates.DateTime(1997,7,29,20,3,0) && dd.date_max[2]==Dates.DateTime(1997,8,9,19,21,12)
        @test ismissing(dd.date_min[3]) && ismissing(dd.date_max[3])
        @test dd.date_min[4]==Dates.DateTime(2020,1,1) && dd.date_max[4]==Dates.DateTime(2020,3,1,12,30,0)
        @test dd.sprof_params==["","","","CHLA DOXY PRES PSAL TEMP"]
        @test dd.bprof_params==["","","NITRATE PRES","DOXY NITRATE PRES"]
        @test eltype(dd.sprof_params)==String
        dd2=GDAC.CSV.read(f_csv2,GDAC.DataFrame;types=Dict(:wmo=>String,:sprof_params=>String,:bprof_params=>String))
        @test dd2.nprof==dd.nprof && dd2.wmo==dd.wmo
        @test ismissing(dd2.date_min[3]) && string(dd2.date_min[4])=="2020-01-01T00:00:00"
        @test_throws ErrorException GDAC.index_summary(f_prof,parameters=true)  # no `parameters` column in the core index

        # no file written unless asked
        n=length(readdir(dir)); GDAC.float_inventory(f_prof,f_sprof,f_bprof)
        @test length(readdir(dir))==n

        # compressed index
        if !isnothing(Sys.which("gzip"))
            f_gz=joinpath(dir,"bprof_copy.txt")
            cp(f_bprof,f_gz); run(`gzip $(f_gz)`)
            @test GDAC.index_floats(f_gz*".gz")==GDAC.index_floats(f_bprof)
        end

        # errors
        @test_throws ErrorException GDAC.index_floats(joinpath(dir,"missing.txt"))
        f_bad=joinpath(dir,"bad.txt")
        write(f_bad,hdr*"file,date\nmeds/profiles\n")
        @test_throws ErrorException GDAC.index_floats(f_bad)
        write(f_bad,hdr*"file,date\nmeds/abc/profiles/x.nc,1\n")
        @test_throws ErrorException GDAC.index_floats(f_bad)
        write(f_bad,hdr*"foo,bar\n1,2\n")
        @test_throws ErrorException GDAC.index_floats(f_bad)
        @test_throws ErrorException GDAC.float_inventory(;root="file://"*joinpath(dir,"nowhere"))
    end
    #END float inventory tests

    #BEGIN prof_date tests
    @testset "prof_date (days since 2000-01-01, CF units)" begin
        DT=Dates.DateTime
        src=NCDatasets.NCDataset(input_file)["JULD"][:]

        # convention : days since 2000-01-01 (negative before), legacy datenum kept for old files
        @test ArgoData.datetime2days(DT(2000,1,1))==0.0
        @test ArgoData.datetime2days(DT(2000,1,2,12))==1.5
        @test ArgoData.datetime2days(DT(1970,1,1))==-10957.0
        @test ArgoData.days2datetime(-10957.0)==DT(1970,1,1)
        @test ArgoData.datenum(DT(1970,1,1))==719529.0
        @test ArgoData.datenum(DT(2000,1,1))==ArgoData.DATENUM_OFFSET
        @test ArgoData.datenum2datetime(719529.0)==DT(1970,1,1)
        for t in (DT(1997,7,29,20,3),DT(2024,12,31,23,59,59),DT(1999,2,28,12))
            @test ArgoData.days2datetime(ArgoData.datetime2days(t))==t
            @test ArgoData.datenum2datetime(ArgoData.datenum(t))==t
            @test ArgoData.datetime2days(t)≈ArgoData.datenum(t)-ArgoData.DATENUM_OFFSET atol=1e-8
        end

        # last day of the year used to fall into the next year
        f=GriddedFields.monthly_climatology_factors
        @test all(f(ArgoData.datetime2days(DT(1970,12,31))) .== f(DT(1970,12,31)))
        @test all(f(ArgoData.datetime2days(DT(1970,6,15,6))) .== f(DT(1970,6,15,6)))
        @test all(f(ArgoData.datetime2days(DT(2003,12,31))) .== f(DT(2003,12,31)))

        # new file : CF units, NCDatasets decodes to DateTime, equal to Argo JULD
        NCDatasets.NCDataset(output_file) do ds
            v=ds["prof_date"]
            @test v.var.attrib["units"]==ArgoData.DATE_UNITS
            @test v.var.attrib["calendar"]==ArgoData.DATE_CALENDAR
            @test v.var.attrib["long_name"]==ArgoData.DATE_LONG_NAME
            @test eltype(v)==Union{Missing,DT}
            @test Array(v)==src
            @test ArgoData.datetime2days.(src)==collect(skipmissing(v.var[:]))
        end

        # readers
        @test ArgoData.toDateTime(MITprofStandard(output_file).date)==src
        @test ArgoData.toDateTime(mp.date)==src

        # MITprof.write keeps date values, units and calendar
        for mps in (mp,[mp,mp])
            f1=tempname()*".nc"
            MITprof.write(f1,mps)
            NCDatasets.NCDataset(f1) do ds
                n=(isa(mps,Array) ? 2 : 1)
                @test length(ds["prof_date"])==n*length(src)
                @test Array(ds["prof_date"])==repeat(src,n)
                @test ds["prof_date"].var.attrib["units"]==ArgoData.DATE_UNITS
                @test ds["prof_date"].var.attrib["calendar"]==ArgoData.DATE_CALENDAR
            end
        end

        # older files (datenum, empty units) : read as numbers, then converted in place
        f2=tempname()*".nc"; cp(output_file,f2)
        NCDatasets.NCDataset(f2,"a") do ds
            v=ds["prof_date"].var
            v[:]=v[:] .+ ArgoData.DATENUM_OFFSET
            v.attrib["units"]=" "
            v.attrib["long_name"]="Julian day since Jan-1-0000"
            delete!(v.attrib,"calendar")
        end
        @test NCDatasets.NCDataset(f2) do ds; eltype(ds["prof_date"]); end==Union{Missing,Float64}
        f2r=tempname()*".nc"; cp(f2,f2r)   #MITprofStandard keeps its file open, so read a copy
        @test ArgoData.toDateTime(MITprofStandard(f2r).date)==src
        @test ArgoData.toDateTime(MITprofStandard(f2r,lazy=true).date)==src
        lon0=NCDatasets.NCDataset(f2) do ds; ds["prof_lon"][:]; end
        @test MITprof.convert_prof_date!(f2)==:converted
        NCDatasets.NCDataset(f2) do ds
            @test eltype(ds["prof_date"])==Union{Missing,DT}
            @test Array(ds["prof_date"])==src
            @test ds["prof_date"].var.attrib["units"]==ArgoData.DATE_UNITS
            @test ds["prof_date"].var.attrib["calendar"]==ArgoData.DATE_CALENDAR
            @test ds["prof_date"].var.attrib["long_name"]==ArgoData.DATE_LONG_NAME
            @test isequal(ds["prof_lon"][:],lon0)
        end
        @test MITprof.convert_prof_date!(f2)==:already

        # files whose dates do not match prof_YYYYMMDD are refused, unless forced
        f3=tempname()*".nc"; cp(output_file,f3)
        NCDatasets.NCDataset(f3,"a") do ds
            v=ds["prof_date"].var
            v[:]=v[:] .+ (ArgoData.DATENUM_OFFSET-1)   #datenum without the +1
            v.attrib["units"]=" "
            delete!(v.attrib,"calendar")
        end
        @test MITprof.convert_prof_date!(f3)==:mismatch
        @test NCDatasets.NCDataset(f3) do ds; eltype(ds["prof_date"]); end==Union{Missing,Float64}
        @test MITprof.convert_prof_date!(f3,force=true)==:converted
    end
    #END prof_date tests

    #BEGIN prof_depth tests
    @testset "MITprof.write : prof_depth" begin
        depth0=NCDatasets.NCDataset(output_file) do ds; ds["prof_depth"][:]; end
        @test !any(ismissing.(depth0))
        for mps in (mp,[mp,mp])
            f1=tempname()*".nc"
            MITprof.write(f1,mps)
            NCDatasets.NCDataset(f1) do ds
                @test isequal(ds["prof_depth"][:],depth0)
                @test ds["prof_depth"].var.attrib["units"]=="m"
            end
        end
        # inputs with different depth levels are refused
        mp2=MITprofStandard(output_file)
        mp3=MITprofStandard(mp2.filename,mp2.lon,mp2.lat,mp2.date,mp2.depth .+ 1.0,mp2.ID,
            mp2.T,mp2.Te,mp2.Tw,mp2.S,mp2.Se,mp2.Sw)
        @test_throws ErrorException MITprof.write(tempname()*".nc",[mp2,mp3])
    end
    #END prof_depth tests

    #BEGIN eager write tests
    @testset "MITprof.write : eager and lazy inputs" begin
        src=NCDatasets.NCDataset(input_file)["JULD"][:]
        mp_eager=MITprofStandard(output_file)              #Arrays
        mp_lazy=MITprofStandard(output_file,lazy=true)     #CFVariables
        @test !isa(mp_eager.lon,NCDatasets.CFVariable)
        @test isa(mp_lazy.lon,NCDatasets.CFVariable)

        f_eager=tempname()*".nc"; MITprof.write(f_eager,mp_eager)
        f_lazy=tempname()*".nc"; MITprof.write(f_lazy,mp_lazy)
        vars=("prof_lon","prof_lat","prof_date","prof_depth","prof_T","prof_Testim","prof_Tweight",
              "prof_S","prof_Sestim","prof_Sweight")
        NCDatasets.NCDataset(f_eager) do d1
        NCDatasets.NCDataset(f_lazy) do d2
        NCDatasets.NCDataset(output_file) do d0
            for v in vars
                @test haskey(d1,v)
                @test isequal(Array(d1[v]),Array(d2[v]))         #eager == lazy
                @test isequal(Array(d1[v]),Array(d0[v]))         #and == the original file
                @test NCDatasets.dimnames(d1[v])==NCDatasets.dimnames(d0[v])
                @test d1[v].var.attrib["units"]==d0[v].var.attrib["units"]
                @test d1[v].var.attrib["long_name"]==d0[v].var.attrib["long_name"]
            end
            @test d1["prof_date"].var.attrib["calendar"]==ArgoData.DATE_CALENDAR
            @test !any(ismissing.(d1["prof_depth"][:]))
        end;end;end

        # several eager inputs, and mixing eager with lazy
        f3=tempname()*".nc"; MITprof.write(f3,[mp_eager,mp_lazy])
        NCDatasets.NCDataset(f3) do ds
            n=length(mp_eager.lon)
            @test length(ds["prof_lon"])==2*n
            @test Array(ds["prof_date"])==repeat(src,2)
            @test isequal(ds["prof_T"][1:n,:],ds["prof_T"][n+1:2n,:])
            @test isequal(ds["prof_depth"][:],mp_eager.depth)
        end

        # inputs read from older files (datenum, empty units) are written in the current convention
        f4=tempname()*".nc"; cp(output_file,f4)
        NCDatasets.NCDataset(f4,"a") do ds
            v=ds["prof_date"].var
            v[:]=v[:] .+ ArgoData.DATENUM_OFFSET
            v.attrib["units"]=" "; delete!(v.attrib,"calendar")
        end
        for lazy in (false,true)
            f5=tempname()*".nc"; MITprof.write(f5,MITprofStandard(f4,lazy=lazy))
            NCDatasets.NCDataset(f5) do ds
                @test Array(ds["prof_date"])==src
                @test ds["prof_date"].var.attrib["units"]==ArgoData.DATE_UNITS
            end
        end
    end
    #END eager write tests

    #BEGIN write id and time tests
    @testset "MITprof.write : prof_ID, prof_YYYYMMDD, prof_HHMMSS" begin
        src=NCDatasets.NCDataset(input_file)["JULD"][:]
        for lazy in (false,true)
            mpx=MITprofStandard(output_file,lazy=lazy)
            f1=tempname()*".nc"; MITprof.write(f1,mpx)
            NCDatasets.NCDataset(f1) do d1
            NCDatasets.NCDataset(output_file) do d0
                #same set of variables as the file made by `MITprof.format`
                @test Set(keys(d1))==Set(keys(d0))
                for v in ("prof_ID","prof_YYYYMMDD","prof_HHMMSS")
                    @test isequal(Array(d1[v]),Array(d0[v]))
                    @test d1[v].var.attrib["long_name"]==d0[v].var.attrib["long_name"]
                end
                @test eltype(d1["prof_ID"].var)==eltype(d0["prof_ID"].var)
            end;end
            f1r=tempname()*".nc"; cp(f1,f1r)
            mp_back=Test.@test_logs MITprofStandard(f1r)   #no "missing IDs" warning
            @test mp_back.ID==mpx.ID
        end

        # [mp,mp] : IDs and times are concatenated
        f2=tempname()*".nc"; MITprof.write(f2,[mp,mp])
        NCDatasets.NCDataset(f2) do ds
            @test length(ds["prof_ID"])==2*length(src)
            @test all(Array(ds["prof_ID"]).==13857)
            @test Array(ds["prof_YYYYMMDD"])[1:length(src)]==Array(ds["prof_YYYYMMDD"])[length(src)+1:end]
        end

        # a file written here can be checked and converted : legacy datenum + empty units -> :converted, not :no_check
        f3=tempname()*".nc"; MITprof.write(f3,mp)
        NCDatasets.NCDataset(f3,"a") do ds
            v=ds["prof_date"].var
            v[:]=v[:] .+ ArgoData.DATENUM_OFFSET
            v.attrib["units"]=" "; delete!(v.attrib,"calendar")
        end
        @test MITprof.convert_prof_date!(f3)==:converted
        NCDatasets.NCDataset(f3) do ds; @test Array(ds["prof_date"])==src; end
    end
    #END write id and time tests

    #BEGIN datetime containers tests
    @testset "dates are DateTime in ProfileNative and eager MITprofStandard" begin
        src=NCDatasets.NCDataset(input_file)["JULD"][:]
        # ProfileNative
        NCDatasets.NCDataset(input_file) do ds
            p=ArgoTools.GetOneProfile(ds,1)
            @test isa(p.date,Dates.DateTime)
            @test p.date==src[1]
            @test p.ymd[1]==Dates.year(src[1])*1e4+Dates.month(src[1])*1e2+Dates.day(src[1])
        end
        # eager MITprofStandard : DateTime, also from a file with datenum + empty units
        mpe=MITprofStandard(output_file)
        @test eltype(mpe.date)==Union{Missing,Dates.DateTime}
        @test mpe.date==src
        f6=tempname()*".nc"; cp(output_file,f6)
        NCDatasets.NCDataset(f6,"a") do ds
            v=ds["prof_date"].var
            v[:]=v[:] .+ ArgoData.DATENUM_OFFSET
            v.attrib["units"]=" "; delete!(v.attrib,"calendar")
        end
        mpo=MITprofStandard(f6)
        @test eltype(mpo.date)==Union{Missing,Dates.DateTime}
        @test mpo.date==src
        @test eltype(MITprofStandard(f6,lazy=true).date[:])==Union{Missing,Float64}  #lazy : as in the file
        # 0.0 is the old placeholder for a missing date
        @test ismissing(ArgoData.toDateTime([0.0])[1])
        # a profile without date goes through `MITprof.write` and the climatology code
        @test ismissing(ArgoData.toDateTime(Union{Missing,Float64}[missing])[1])
    end
    #END datetime containers tests

    #BEGIN cf attributes tests
    @testset "CF attributes (standard_name, coordinates)" begin
        src=NCDatasets.NCDataset(input_file)["JULD"][:]
        want=Dict("prof_lon"=>"longitude","prof_lat"=>"latitude","prof_date"=>"time","prof_depth"=>"depth",
                  "prof_T"=>"sea_water_potential_temperature","prof_Testim"=>"sea_water_potential_temperature",
                  "prof_S"=>"sea_water_practical_salinity")
        f7=tempname()*".nc"; MITprof.write(f7,MITprofStandard(output_file))
        for fil in (output_file,f7)   #from `MITprof.format` and from `MITprof.write`
            NCDatasets.NCDataset(fil) do ds
                for (v,sn) in want
                    @test ds[v].var.attrib["standard_name"]==sn
                end
                @test ds["prof_depth"].var.attrib["positive"]=="down"
                for v in ("prof_T","prof_S","prof_Testim","prof_Sestim","prof_Tweight","prof_Sweight")
                    @test ds[v].var.attrib["coordinates"]=="prof_date prof_lat prof_lon prof_depth"
                    for c in split(ds[v].var.attrib["coordinates"])
                        @test haskey(ds,c)
                    end
                end
                @test !haskey(ds.attrib,"featureType") && !haskey(ds.attrib,"Conventions")
                @test Array(ds["prof_date"])==src       #still decoded to DateTime
            end
        end

        # on an existing file, in place : data and units unchanged, idempotent
        f8=tempname()*".nc"; cp(output_file,f8)
        NCDatasets.NCDataset(f8,"a") do ds
            for v in ("prof_lon","prof_T"), k in ("standard_name","coordinates")
                haskey(ds[v].var.attrib,k) ? delete!(ds[v].var.attrib,k) : nothing
            end
        end
        before=NCDatasets.NCDataset(f8) do ds; Dict(v=>(ds[v].var[:],ds[v].var.attrib["units"]) for v in ("prof_lon","prof_T","prof_date")); end
        MITprof.add_cf_attributes!(f8); MITprof.add_cf_attributes!(f8)
        NCDatasets.NCDataset(f8) do ds
            @test ds["prof_lon"].var.attrib["standard_name"]=="longitude"
            @test ds["prof_T"].var.attrib["standard_name"]=="sea_water_potential_temperature"
            for v in ("prof_lon","prof_T","prof_date")
                @test isequal(ds[v].var[:],before[v][1])
                @test ds[v].var.attrib["units"]==before[v][2]
            end
        end
    end
    #END cf attributes tests

    #BEGIN units tests
    @testset "units strings are valid UDUNITS" begin
        units=Dict("prof_lon"=>"degrees_east","prof_lat"=>"degrees_north","prof_depth"=>"m",
            "prof_YYYYMMDD"=>"1","prof_HHMMSS"=>"1",
            "prof_T"=>"degree_Celsius","prof_Testim"=>"degree_Celsius","prof_Tweight"=>"K-2",
            "prof_S"=>"1","prof_Sestim"=>"1","prof_Sweight"=>"1",
            "prof_date"=>ArgoData.DATE_UNITS)
        f9=tempname()*".nc"; MITprof.write(f9,MITprofStandard(output_file))
        for fil in (output_file,f9)   #from `MITprof.format` and from `MITprof.write`
            NCDatasets.NCDataset(fil) do ds
                for (v,u) in units
                    @test ds[v].var.attrib["units"]==u
                end
                @test !haskey(ds["prof_ID"].var.attrib,"units")
            end
        end
    end
    #END units tests

    #BEGIN temperature type tests
    @testset "prof_T : potential or in situ temperature is documented" begin
        pot="sea_water_potential_temperature"
        # default : MITprof.format converts to potential temperature
        NCDatasets.NCDataset(output_file) do ds
            @test ds.attrib["temperature_type"]=="potential"
            @test occursin("sw_ptmp",ds.attrib["potential_temperature_method"])
            @test ds["prof_T"].var.attrib["standard_name"]==pot
            @test ds["prof_T"].var.attrib["long_name"]=="Potential temperature"
            @test ds["prof_Testim"].var.attrib["standard_name"]==pot
            @test occursin("Potential",ds["prof_Testim"].var.attrib["long_name"])
        end
        # MITprof.write copies the record from the input file
        f10=tempname()*".nc"; MITprof.write(f10,MITprofStandard(output_file))
        NCDatasets.NCDataset(f10) do ds
            @test ds.attrib["temperature_type"]=="potential"
            @test ds["prof_T"].var.attrib["standard_name"]==pot
            @test ds["prof_T"].var.attrib["long_name"]=="Potential temperature"
        end
        # no record (older file, or no input file on disk) : prof_T is not labeled, the atlas still is
        mp0=MITprofStandard(output_file)
        mp1=MITprofStandard(tempname()*"_MITprof.nc",mp0.lon,mp0.lat,mp0.date,mp0.depth,mp0.ID,
            mp0.T,mp0.Te,mp0.Tw,mp0.S,mp0.Se,mp0.Sw)
        f11=tempname()*".nc"; MITprof.write(f11,mp1)
        NCDatasets.NCDataset(f11) do ds
            @test !haskey(ds.attrib,"temperature_type")
            @test !haskey(ds["prof_T"].var.attrib,"standard_name")
            @test ds["prof_Testim"].var.attrib["standard_name"]==pot
        end
        # add_cf_attributes! on such a file : :unknown leaves prof_T alone, the default assumes potential
        f12=tempname()*".nc"; cp(f11,f12)
        MITprof.add_cf_attributes!(f12,temperature=:unknown)
        NCDatasets.NCDataset(f12) do ds; @test !haskey(ds["prof_T"].var.attrib,"standard_name"); end
        MITprof.add_cf_attributes!(f12)
        NCDatasets.NCDataset(f12) do ds
            @test ds["prof_T"].var.attrib["standard_name"]==pot
            @test ds.attrib["temperature_type"]=="potential"
        end
        MITprof.add_cf_attributes!(f12,temperature=:insitu)
        NCDatasets.NCDataset(f12) do ds
            @test ds["prof_T"].var.attrib["standard_name"]=="sea_water_temperature"
            @test ds.attrib["temperature_type"]=="in situ"
        end
        @test_throws ErrorException MITprof.add_cf_attributes!(f12,temperature=:other)
        # in situ temperature : MITprof.format with TPOTfromTINSITU=false
        f13=joinpath(mktempdir(),"13857_MITprof.nc")   #the writer takes the WMO number from the file name
        meta=ArgoTools.meta(input_file,f13); meta["TPOTfromTINSITU"]=false
        MITprof.format(meta,gridded_fields,input_file,f13)
        NCDatasets.NCDataset(f13) do d13
        NCDatasets.NCDataset(output_file) do d0
            @test d13.attrib["temperature_type"]=="in situ"
            @test !haskey(d13.attrib,"potential_temperature_method")
            @test d13["prof_T"].var.attrib["standard_name"]=="sea_water_temperature"
            @test d13["prof_T"].var.attrib["long_name"]=="In situ temperature"
            @test d13["prof_Testim"].var.attrib["standard_name"]==pot   #the atlas is potential temperature
            dT=collect(skipmissing(Array(d13["prof_T"]) .- Array(d0["prof_T"])))
            @test all(>=(-1e-9),dT) && maximum(dT)>0.01   #in situ is warmer than potential temperature at depth
        end;end
        # a file of this kind keeps its type when rewritten by MITprof.write
        f14=tempname()*".nc"; MITprof.write(f14,MITprofStandard(f13))
        NCDatasets.NCDataset(f14) do ds
            @test ds.attrib["temperature_type"]=="in situ"
            @test ds["prof_T"].var.attrib["standard_name"]=="sea_water_temperature"
        end
    end
    #END temperature type tests

    #BEGIN geostats helpers tests (offline, synthetic data)
    @testset "MITprofAnalysis : csv_of_variables, csv_of_levels, trim_high_cost, stat_df" begin
        MA=ArgoData.MITprofAnalysis; MS=ArgoData.MITprofStat
        DF=MA.DataFrame; CSV=MA.CSV
        function mkfile(f,np,nz;levels_first=false)
            NCDatasets.NCDataset(f,"c") do ds
                NCDatasets.defDim(ds,"iPROF",np); NCDatasets.defDim(ds,"iDEPTH",nz)
                if levels_first
                    v=NCDatasets.defVar(ds,"prof_T",Float64,("iDEPTH","iPROF"))
                    v[:,:]=[100.0*p+z for z in 1:nz, p in 1:np]
                else
                    v=NCDatasets.defVar(ds,"prof_T",Float64,("iPROF","iDEPTH"))
                    v[:,:]=[100.0*p+z for p in 1:np, z in 1:nz]
                end
            end
        end
        d=mktempdir()
        mkfile(joinpath(d,"a.nc"),3,55)    #fewer profiles than levels
        mkfile(joinpath(d,"b.nc"),40,20)
        mkfile(joinpath(d,"c.nc"),5,20,levels_first=true)
        csv=joinpath(d,"pos.csv"); CSV.write(csv,DF(date=1:48))
        x=MA.csv_of_variables("prof_T",path=d,csv=csv)
        @test size(x)==(48,55)
        @test x[2,7]==207.0 && x[3,55]==355.0
        @test x[4,1]==101.0 && x[43,20]==4020.0 && ismissing(x[4,21])
        @test x[44,3]==103.0 && x[48,20]==520.0 && ismissing(x[48,25])
        @test_throws ErrorException MA.csv_of_variables("prof_T",path=d,csv=csv,nlev=30)
        CSV.write(csv,DF(date=1:47))
        @test_throws ErrorException MA.csv_of_variables("prof_T",path=d,csv=csv)
        CSV.write(csv,DF(date=1:49))
        @test_throws ErrorException MA.csv_of_variables("prof_T",path=d,csv=csv)
        CSV.write(csv,DF(date=1:48))
        CSV.write(joinpath(d,"prof_T.csv"),DF(MA.csv_of_variables("prof_T",path=d,csv=csv),:auto))
        @suppress MA.csv_of_levels(0,path=d,csv=csv,nlev=4)
        @test isfile(joinpath(d,"k4.csv")) && !isfile(joinpath(d,"k5.csv"))
        @test CSV.read(joinpath(d,"k2.csv"),DF).T[1:3]==[102.0,202.0,302.0]

        df=DF(Tw=[1.0,1.0,1.0],Td=[1.0,2.0,3.0],Sw=[1.0,1.0,1.0],Sd=[1.0,1.0,3.0])  #Tw*Td^2 = 1,4,9
        @test size(MA.trim_high_cost(df,:T),1)==2
        @test size(MA.trim_high_cost(df,:T,fcmax=1.0),1)==1
        @test size(MA.trim_high_cost(df,:T,fcmax=10.0),1)==3
        @test size(MA.trim_high_cost(df,:S,fcmax=0.5),1)==0
        @test size(MA.trim_high_cost(df,:TS,fcmax=4.0),1)==2

        df=DF(pos=[1,1,1,1,1,2,2],x=[1.0,2.0,3.0,4.0,100.0,5.0,7.0])
        s=MS.stat_df(df,:pos,:x)
        @test names(s)==["pos","n","mean","median","bias","err"]
        #a window without profiles gives an empty DataFrame, not an error
        s0=MS.stat_df(MA.DataFrame(pos=Int[],x=Float64[]),:pos,:x)
        @test size(s0,1)==0 && names(s0)==names(s)
        @test s.n==[5,2] && s.median==[3.0,6.0] && s.mean[1]==22.0 && isnan(s.err[2])
        ar=Array{Union{Missing,Float64}}(missing,3)
        MS.stat_grid!(ar,df,:x,:median)
        @test ar[1]==3.0 && ar[2]==6.0 && ismissing(ar[3])
    end

    @testset "MITprofAnalysis : csv_of_positions (profiles = levels, missing date)" begin
        MA=ArgoData.MITprofAnalysis
        Γ=MeshArrays.GridLoad(ID=:LLC90,option=:light)
        function mkprof(f,np,nz;nodate=Int[])
            NCDatasets.NCDataset(f,"c") do ds
                NCDatasets.defDim(ds,"iPROF",np); NCDatasets.defDim(ds,"iDEPTH",nz)
                for (n,x) in (("prof_lon",range(-60,-40,np)),("prof_lat",range(10,30,np)))
                    NCDatasets.defVar(ds,n,Float64,("iPROF",))[:]=collect(x)
                end
                v=NCDatasets.defVar(ds,"prof_date",Float64,("iPROF",),attrib=["units"=>ArgoData.DATE_UNITS,
                    "calendar"=>ArgoData.DATE_CALENDAR,"_FillValue"=>-9999.0])
                v[:]=[i in nodate ? missing : 7000.0+i for i in 1:np]
                NCDatasets.defVar(ds,"prof_depth",Float64,("iDEPTH",))[:]=collect(1.0:nz)
                NCDatasets.defVar(ds,"prof_ID",Int64,("iPROF",))[:]=fill(1234,np)
                for n in ("prof_T","prof_Testim","prof_Tweight","prof_S","prof_Sestim","prof_Sweight")
                    NCDatasets.defVar(ds,n,Float64,("iPROF","iDEPTH"),attrib=["_FillValue"=>-9999.0])[:,:]=
                        [(n in ("prof_T","prof_S") && z>i ? missing : 1.0) for i in 1:np, z in 1:nz]  #profile i has i levels
                end
            end
        end
        d=mktempdir()
        mkprof(joinpath(d,"sq.nc"),55,55,nodate=[3])   #as many profiles as levels
        df=MA.csv_of_positions(d,Γ)
        @test size(df,1)==55
        @test df.nbT==collect(1:55) && df.nbS==collect(1:55)
        @test ismissing(df.date[3]) && count(ismissing,df.date)==1 && !ismissing(df.date[4])
        #rows still match csv_of_variables
        csv=joinpath(d,"pos.csv"); MA.CSV.write(csv,df)
        x=MA.csv_of_variables("prof_T",path=d,csv=csv)
        @test [count(!ismissing,x[i,:]) for i in 1:55]==df.nbT
        #missing dates survive the csv round trip, subset and trim leave them out
        df1=MA.CSV.read(csv,MA.DataFrame)
        @test ismissing(df1.date[3])
        d0=Dates.DateTime(2000,1,1); d1=Dates.DateTime(2100,1,1)
        @test size(MA.subset(df1,dates=(d0,d1)),1)==54
        @test size(MA.subset(df1),1)==55
        df1.T=fill(1.0,55); df1.Te=fill(1.0,55); df1.Tw=fill(1.0,55)
        @test size(MA.trim(df1,:T),1)==54
        #temporal factors : missing for the profile without a date, same as the all-valid case elsewhere
        MA.add_climatology_factors!(df1)
        @test ismissing(df1.fac0[3]) && ismissing(df1.rec0[3]) && !any(ismissing,df1.fac0[[1,2,4]])
        @test all(df1.fac0[[1,2,4]].+df1.fac1[[1,2,4]].≈1.0)
        ok=MA.DataFrame(date=df1.date[[1,2,4]])
        MA.add_climatology_factors!(ok)
        @test ok.fac0==df1.fac0[[1,2,4]] && ok.rec1==df1.rec1[[1,2,4]] && eltype(ok.rec0)==Int
    end
    #END geostats helpers tests

    pth=dirname(output_file)
    fil=basename(output_file)
    nt,np,nz,cost=MITprofAnalysis.cost_functions(pth,"prof_T",fil)
    @test isapprox(cost[1],1.491756065)

    ##

    Γ=MeshArrays.GridLoad(ID=:LLC90,option=:light)
    pth=MITprof.default_path

    files=MITprof.download(ids=5,path=pth) #ids=5 for 2002
#    files=["MITprof_Argo_2002.nc"]
    df=MITprofAnalysis.csv_of_positions(pth,Γ,files[1])
    csv_file=joinpath(pth,"profile_positions.csv")
    MITprof.CSV.write(csv_file, df)
    list_v=("prof_T","prof_Testim","prof_Tweight","prof_S","prof_Sestim","prof_Sweight")
    for v in list_v
      tmp=MITprofAnalysis.csv_of_variables(v,csv=csv_file,path=pth)
      temp_file=joinpath(pth,"$(v).csv")
      MITprofAnalysis.CSV.write(temp_file,MITprofAnalysis.DataFrame(tmp,:auto))      
    end
    MITprofAnalysis.csv_of_levels(10)
    @test isfile(joinpath(pth,"k10.csv"))

    df=MITprofAnalysis.read_pos_level(10)

    tmp=MITprofAnalysis.prepare_interpolation(Γ,df.lon,df.lat)
    np=size(tmp[1],1)
    co=[(f=tmp[1][ii,:],i=tmp[2][ii,:],j=tmp[3][ii,:],w=tmp[4][ii,:]) for ii in 1:np]
    fil=joinpath(pth,"profile_coeffs.jld2")
    MITprofAnalysis.save_object(fil,co)

    MITprofAnalysis.add_coeffs!(df)
    df=MITprofAnalysis.CSV.read(joinpath(pth,"profile_positions.csv"),MITprofAnalysis.DataFrame)
    MITprofAnalysis.add_level!(df,10)
    @test "T" in names(df)
    
    #more 

    df=MITprofAnalysis.trim(df,:TS)
    df.pos=MITprofAnalysis.parse_pos.(df.pos)
    df.Td=df.T-df.Te
    df.Sd=df.S-df.Se
    df=MITprofAnalysis.trim_high_cost(df,:T,fcmax=5.0)  
    MITprofAnalysis.add_climatology_factors!(df)
    MITprofAnalysis.add_tile!(df,Γ,30)  
    d0=Dates.DateTime("2002-01-01T00:00:00")
    d1=Dates.DateTime("2002-02-01T00:00:00")
    df1=MITprofAnalysis.subset(df,dates=(d0,d1))
    df2=MITprofAnalysis.subset(df,lons=(-180,0),lats=(20,50),dates=(d0,d1))
    @test !isempty(df2)

    G=GriddedFields.load()
    P=( variable=:Td, level=10, year=2002, month=1, input_path=MITprof.default_path,
        statistic=:mean, npoint=9, nmon=3, rng=(-1.0,1.0))
    df1=MITprofAnalysis.trim( MITprofAnalysis.read_pos_level(P.level,path=P.input_path),:T )
    GriddedFields.update_tile!(G,P.npoint)
    ar1=G.array()
    sta1=MITprofStat.stat_monthly!(ar1,df1,P.variable,P.statistic,P.year,P.month,G,nmon=P.nmon)
    @test !isempty(sta1)

    ##

    file,list=MITprofStat.geostat_config(output_path=MITprof.default_path,years=2002:2002)

    for nmap in 1:size(list,1)
      MITprofStat.stat_driver(; varia=:Td, level=10,
      nmap=nmap, sta=:mean, output_path=MITprof.default_path, output_to_file=true)
    end

    G=GriddedFields.load()
    x=MITprofStat.stat_combine(G,10,:Td, 12,input_path=MITprof.default_path)
    @test !isempty(x)
    xd=MITprofStat.stat_combine(G,10,:Td, 12,input_path=MITprof.default_path,sta=:median)
    @test size(xd)==size(x) && !isequal(xd,x)
    @test_throws ErrorException MITprofStat.stat_combine(G,10,:Td, 12,input_path=MITprof.default_path,sta=:nope)

    #salinity : stat_driver reads the salinity columns for varia=:Sd
    for nmap in 1:size(list,1)
      MITprofStat.stat_driver(; varia=:Sd, level=10,
      nmap=nmap, sta=:mean, output_path=MITprof.default_path, output_to_file=true)
    end
    xs=MITprofStat.stat_combine(G,10,:Sd, 12,input_path=MITprof.default_path)
    @test size(xs)==size(x) && !isempty(xs)
    @test_throws ErrorException MITprofStat.stat_driver(; varia=:T, level=10, nmap=1, sta=:mean, output_path=MITprof.default_path)

    ##
    
    dates=[ArgoTools.DateTime(2011,1,10) ArgoTools.DateTime(2011,1,20)]
    (fac0,fac1,rec0,rec1)=GriddedFields.monthly_climatology_factors(dates)
    (fac0,fac1,rec0,rec1)=GriddedFields.monthly_climatology_factors(dates[1])
    @test isapprox(fac0,0.20967741935483875)
    @test rec0==12

    ##

    ArgoFiles.scan_txt("ar_index_global_prof.txt",do_write=true)
    @test isfile(joinpath(tempdir(),"ar_index_global_prof.csv"))

    ArgoFiles.scan_txt("argo_synthetic-profile_index.txt",do_write=true)
    @test isfile(joinpath(tempdir(),"argo_synthetic-profile_index.csv"))

    b=read(OneArgoFloat(),wmo=2900668)
    @test isa(b,OneArgoFloat)

    f1=CairoMakie.plot(b,option=:samples)
    f2=CairoMakie.plot(b,option=:TS)
    f3=CairoMakie.plot(b,option=:standard)
    @test isa(f3,CairoMakie.Figure)

end

@testset "ArgoParquet.jl" begin
    folder_pq=Argo_parquet.sample_download("ARGO_PHY_SAMPLE_QC")
    da=Argo_parquet.Dataset(folder_pq)
    df2=Argo_parquet.get_subset_region(da.Dataset)
    (lo,la,te)=Argo_parquet.get_lon_lat_temp(df2)
    (lo,la,te)=Argo_parquet.get_positions(df2)
    df3=Argo_parquet.get_subset_float(da.Dataset,ID=1901730)
    @test isa(df3,Argo_parquet.DataFrame)
end


