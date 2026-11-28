import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:diffutil_sliverlist/diffutil_sliverlist.dart';
import 'package:flutter/foundation.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/subjects.dart';

import 'extensions.dart';
import 'journey_detail_widget.dart';
import 'location_searcher.dart';
import 'main.dart';
import 'map_widget.dart';
import 'network/planera_resa.dart';
import 'network/traffic_situations.dart';
import 'network/trafikverket.dart';
import 'network/vehicle_positions.dart';
import 'options_panel.dart';
import 'utils.dart';

class DepartureBoardResultWidget extends StatefulWidget {
  final Location _initialLocation;
  final StopLocation? _initialDirection;
  final DateTime? _initialDateTime;
  final DepartureBoardOptions _departureBoardOptions;

  const DepartureBoardResultWidget(this._initialLocation, this._initialDateTime, this._departureBoardOptions,
      {StopLocation? direction, super.key})
      : _initialDirection = direction;

  @override
  State<DepartureBoardResultWidget> createState() => _DepartureBoardResultWidgetState();
}

class _DepartureBoardResultWidgetState extends State<DepartureBoardResultWidget> with WidgetsBindingObserver {
  late Location _location;
  late StopLocation? _direction;
  Timer? _timer;
  DateTime? _dateTime;
  final GlobalKey<RefreshIndicatorState> _refreshKey = GlobalKey();
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  DepartureBoardState _state = DepartureBoardState();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _location = widget._initialLocation;
    _direction = widget._initialDirection;
    _dateTime = widget._initialDateTime;
    _updateDepartureBoard();
    _initTimer(updateIntermittently: false);
    TickerMode.getValuesNotifier(context).addListener(_onTickerModeChange);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final newNotifier = TickerMode.getValuesNotifier(context);
    if (_tickerModeNotifier != newNotifier) {
      _tickerModeNotifier?.removeListener(_onTickerModeChange);
      _tickerModeNotifier = newNotifier;
      _tickerModeNotifier?.addListener(_onTickerModeChange);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _departureStreamController.close();
    _trafficSituationSubject.close();
    _tickerModeNotifier?.removeListener(_onTickerModeChange);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _timer?.isActive == true) {
      _timer?.cancel();
    } else if (state == AppLifecycleState.resumed &&
        _timer?.isActive == false &&
        ModalRoute.of(context)?.isCurrent == true) {
      _initTimer();
    }
  }

  void _onTickerModeChange() {
    if (TickerMode.getValuesNotifier(context).value.enabled) {
      if (_timer?.isActive == false) {
        _initTimer();
      }
    } else {
      _timer?.cancel();
    }
  }

  void _initTimer({bool updateIntermittently = true}) {
    _timer?.cancel();
    _timer =
        Timer.periodic(const Duration(seconds: 15), (_) => _updateDepartureBoard(addOnlyOnce: true, ignoreError: true));
    if (updateIntermittently) _updateDepartureBoard(addOnlyOnce: true, ignoreError: true);
  }

  StreamController<Iterable<Departure>> _departureStreamController = StreamController.broadcast();
  BehaviorSubject<Iterable<TS>> _trafficSituationSubject = BehaviorSubject();

  Future<void> _handleRefresh() async => _updateDepartureBoard(addOnlyOnce: true, ignoreError: true);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        appBar: AppBar(
            title: StreamBuilder(
                stream: _departureStreamController.stream,
                builder: (context, snapshot) {
                  void onTap(bool longPress) async {
                    if (longPress && _direction != null) {
                      setState(() {
                        _direction = null;
                        _state = DepartureBoardState();
                      });
                    } else {
                      Location? result = await Navigator.push(
                          context,
                          PageRouteBuilder(
                            pageBuilder: (_, __, ___) => longPress
                                ? LocationSearcherWidget('Ange riktning', true, _direction)
                                : LocationSearcherWidget('Ange hållplats', true, _location),
                            transitionDuration: Duration.zero,
                            reverseTransitionDuration: Duration.zero,
                          ));

                      if (result == null) return;

                      setState(() {
                        if (longPress) {
                          _direction = result as StopLocation?;
                        } else {
                          _location = result;
                        }
                        _state = DepartureBoardState();
                      });
                    }

                    _departureStreamController.close();
                    _departureStreamController = StreamController.broadcast();

                    _trafficSituationSubject.close();
                    _trafficSituationSubject = BehaviorSubject();

                    _updateDepartureBoard();
                    _initTimer(updateIntermittently: false);
                  }

                  return InkWell(onTap: () => onTap(false), onLongPress: () => onTap(true), child: _title());
                }),
            actions: <Widget>[
              PopupMenuButton(
                  onSelected: (action) {
                    switch (action) {
                      case MenuAction.addToHomeScreen:
                        return _createShortcut();
                      case MenuAction.showEarlierDepartures:
                        var duration =
                            _state.departureFrequency != null ? 5.0 / _state.departureFrequency! : 60;
                        _dateTime = (_dateTime ?? DateTime.now()).subtract(Duration(minutes: duration.ceil()));
                        _updateDepartureBoard(addOnlyOnce: true, ignoreError: true);
                        _refreshKey.currentState?.show();
                        break;
                      case MenuAction.showMoreDepartures:
                        if (_state.timeSpan != null && _state.timeSpan != 1439) {
                          _state.timeSpan = min(_state.timeSpan! + 15, 1439);
                        } else {
                          _state.limit = (_state.limit ?? 20) + 20;
                          _state.target = _state.limit;
                        }
                        _updateDepartureBoard(addOnlyOnce: true, ignoreError: true);
                        _refreshKey.currentState?.show();
                        break;
                      default:
                    }
                  },
                  itemBuilder: (BuildContext context) => [
                        if (supportShortcuts)
                          const PopupMenuItem(
                              value: MenuAction.addToHomeScreen,
                              child: ListTile(
                                  leading: Icon(Icons.add_to_home_screen),
                                  title: Text('Skapa genväg'),
                                  visualDensity: VisualDensity.compact)),
                        const PopupMenuItem(
                            value: MenuAction.showEarlierDepartures,
                            child: ListTile(
                                leading: Icon(Icons.history),
                                title: Text('Visa tidigare avgångar'),
                                visualDensity: VisualDensity.compact)),
                        const PopupMenuItem(
                            value: MenuAction.showMoreDepartures,
                            child: ListTile(
                                leading: Icon(Icons.update),
                                title: Text('Visa fler avgångar'),
                                visualDensity: VisualDensity.compact))
                      ])
            ]),
        backgroundColor: cardBackgroundColor(context),
        body: SystemGestureArea(
          child: RefreshIndicator(
            key: _refreshKey,
            onRefresh: () => _handleRefresh(),
            child: StreamBuilder<Iterable<Departure>>(
                builder: (context, departureBoard) {
                  if (departureBoard.connectionState == ConnectionState.waiting) return loadingPage();
                  if (!departureBoard.hasData) return ErrorPage(_updateDepartureBoard, error: departureBoard.error);
                  if (departureBoard.data!.isEmpty) {
                    return SafeArea(
                      child: Column(
                        children: [
                          Expanded(child: noDataPage('Inga avgångar hittades')),
                          StreamBuilder(
                              stream: _trafficSituationSubject.stream,
                              builder: (context, snapshot) =>
                                  snapshot.data != null ? displayTSs(snapshot.data!) : Container())
                        ],
                      ),
                    );
                  }
                  var bgColor = Theme.of(context).cardColor;
                  return CustomScrollView(slivers: [
                    if (_dateTime != null && departureBoard.data!.isNotEmpty) dateBar(_dateTime!),
                    SliverSafeArea(
                      sliver: departureBoardList(departureBoard.data!, bgColor,
                          tsStream: _trafficSituationSubject.stream, onTap: (context, departure) {
                        _timer?.cancel();
                        Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (context) {
                          return JourneyDetailsWidget(
                              DepartureDetailsRef.fromDeparture(departure), departure.serviceJourney);
                        })).then((_) => _initTimer());
                      }, onLongPress: (context, departure) {
                        Navigator.of(context, rootNavigator: true)
                            .push<MapWidget>(MaterialPageRoute(builder: (context) {
                          _timer?.cancel();
                          return MapWidget([
                            MapJourney(
                                journeyDetailsRef: DepartureDetailsRef.fromDeparture(departure),
                                refStopPointGid: departure.stopPoint.gid,
                                focusJid: departure.serviceJourney.gid,
                                focusTrainNumber: departure.isTrain ? departure.trainNumber : null)
                          ]);
                        })).then((_) => _initTimer());
                      }),
                      bottom: false,
                    ),
                    trafficSituationWidget(_trafficSituationSubject.stream)
                  ]);
                },
                stream: _departureStreamController.stream),
          ),
        ));
  }

  Widget _title() {
    var text = _location is CurrentLocation
        ? Row(
            children: [
              const Icon(Icons.my_location),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(
                      (_location as CurrentLocation).cachedLocation?.name.firstPart() ??
                          _location.getName().split(', ').last.capitalize(),
                      overflow: TextOverflow.fade)),
            ],
          )
        : Text(_location.name.firstPart(), overflow: TextOverflow.fade);

    return _direction == null
        ? text
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            text,
            Text('mot ${_direction!.name.firstPart()}',
                overflow: TextOverflow.fade, style: const TextStyle(fontSize: 14, color: Colors.white70))
          ]);
  }

  Future<void> _updateDepartureBoard({bool addOnlyOnce = false, bool ignoreError = false}) async {
    String stopAreaGid;
    if (_location is CurrentLocation) {
      try {
        StopLocation? location = await (_location as CurrentLocation)
            .location(onlyStops: true, forceRefresh: true, requestPermissions: !ignoreError) as StopLocation?;
        if (location == null) throw NoLocationError();
        stopAreaGid = location.gid;
      } catch (e) {
        if (!_departureStreamController.isClosed) _departureStreamController.addError(e);
        return;
      }
    } else {
      stopAreaGid = (_location as StopLocation).gid;
    }
    await getDepartureBoard(_departureStreamController, stopAreaGid, _dateTime, widget._departureBoardOptions,
        _direction, _location.position, _state,
        addOnlyOnce: addOnlyOnce, ignoreError: ignoreError, tsSubject: _trafficSituationSubject);
  }

  void _createShortcut() {
    Map<String, String> params = {};

    if (_location is CurrentLocation) {
      params['currentLocation'] = 'true';
    } else if (_location is StopLocation) {
      params['id'] = (_location as StopLocation).gid;
      params['name'] = _location.name;
      params['lat'] = _location.position.latitude.toString();
      params['lon'] = _location.position.longitude.toString();
    }

    if (_direction != null) {
      params['dirId'] = _direction!.gid;
      params['dirName'] = _direction!.name;
      params['dirLat'] = _direction!.position.latitude.toString();
      params['dirLon'] = _direction!.position.longitude.toString();
    }

    if (widget._departureBoardOptions.includeArrivals) {
      params['includeArrivals'] = 'true';
    }

    var uri = Uri(scheme: 'resecentrum', host: 'board', queryParameters: params);

    var icon = _location is StopLocation ? getStopIconString(_location as StopLocation) : 'my_location';

    var summary = widget._departureBoardOptions.summary;

    createShortcut(context, uri.toString(), _location.name.firstPart(), icon, summary);
  }
}

Future<void> getDepartureBoard(
    StreamController streamController,
    String stopAreaGid,
    DateTime? dateTime,
    DepartureBoardOptions departureBoardOptions,
    StopLocation? direction,
    LatLng stopPosition,
    DepartureBoardState state,
    {bool addOnlyOnce = false,
    bool secondPass = false,
    bool ignoreError = false,
    BehaviorSubject? tsSubject}) async {
  try {
    var (transportModes, transportSubModes) = departureBoardOptions.transportModes(includeWalk: false);

    var departuresRequest = PlaneraResa.departures(stopAreaGid,
        startDateTime: dateTime,
        timeSpanInMinutes: state.timeSpan,
        limit: state.limit,
        directionGid: direction?.gid,
        transportModes: transportModes,
        transportSubModes: transportSubModes);

    Future<Iterable<Departure>?>? arrivalsRequest;
    if (departureBoardOptions.includeArrivals && direction == null) {
      arrivalsRequest = PlaneraResa.arrivals(stopAreaGid,
              startDateTime: dateTime,
              timeSpanInMinutes: state.timeSpan,
              limit: state.limit,
              transportModes: transportModes,
              transportSubModes: transportSubModes)
          .suppress();
    }

    Future<Iterable<TrafficSituation>?>? ts;
    if (tsSubject != null && !secondPass) {
      ts = TrafficSituations.getTrafficSituationsForStopArea(stopAreaGid).suppress();
    }

    var departures = await departuresRequest;

    var result = departures.toList();

    var needDepartedCheck = result.where((d) {
      var timeLeft = d.time.difference(DateTime.now());
      var minutesLeft = timeLeft.minutesRounded();
      return !d.isTrain && d.estimatedTime == null && minutesLeft >= -1 && minutesLeft <= 5 && !d.isCancelled;
    });

    if (needDepartedCheck.isNotEmpty) {
      Iterable<VehiclePosition>? positions = await VehiclePositions.getPositions(
          needDepartedCheck.map((d) => d.serviceJourney.gid).toList(growable: false));
      for (VehiclePosition vehiclePosition in positions ?? []) {
        var departure = needDepartedCheck.firstWhere((d) => d.serviceJourney.gid == vehiclePosition.journeyId);
        if (hasDeparted(vehiclePosition, departure.stopPoint.position)) departure.state = DepartureState.departed;
      }
    }

    var lastPlannedTime = maxBy(result, (departure) => departure.plannedTime)?.plannedTime;
    var lastEstimatedTime = maxBy(result, (departure) => departure.time)?.time;

    if (departureBoardOptions.includeArrivals) {
      var arrivals = await arrivalsRequest;

      if (arrivals != null) {
        arrivals = arrivals.where((a) =>
            !result.any((d) => d.detailsReference == a.detailsReference) &&
            (result.length >= (state.limit ?? 20)).implies(lastPlannedTime != null &&
                lastEstimatedTime != null &&
                a.plannedTime.isBefore(lastPlannedTime) &&
                a.time.isBefore(lastEstimatedTime)) &&
            !(dateTime == null && a.plannedTime.isBefore(DateTime.now())));
        result.addAll(arrivals);
      }
    }

    var lastPass = true;
    var secondPassDone = false;

    // If the next 20 departures does not include all departures within the next 15 minutes.
    if (result.length >= 20 &&
        lastPlannedTime!.isBefore((dateTime ?? DateTime.now()).add(const Duration(minutes: 15))) &&
        state.timeSpan != 15 &&
        !secondPass) {
      state.timeSpan = 15;
      state.limit = 10000;
      getDepartureBoard(streamController, stopAreaGid, dateTime, departureBoardOptions, direction, stopPosition, state,
              secondPass: true, ignoreError: ignoreError, tsSubject: tsSubject)
          .whenComplete(() => secondPassDone = true);
      if (addOnlyOnce) return;
      lastPass = false;
    }

    if (result.length < (state.target ?? 20) && state.timeSpan != 1439 && !secondPass) {
      state.timeSpan = 1439;
      state.limit = state.target;
      getDepartureBoard(streamController, stopAreaGid, dateTime, departureBoardOptions, direction, stopPosition, state,
              secondPass: true, ignoreError: ignoreError, tsSubject: tsSubject)
          .whenComplete(() => secondPassDone = true);
      if (addOnlyOnce) return;
      lastPass = false;
    }

    // Workaround for bug in API where some departures after midnight are missing when direction is set.
    if (lastPass && direction != null) {
      DateTime? startDateTime;
      if (departures.length < 20 || (dateTime ?? DateTime.now()).day != departures.last.plannedTime.day) {
        startDateTime = (dateTime ?? DateTime.now()).startOfNextDay();
      } else if (!departures.last.plannedTime.isSameTransportDayAs(dateTime ?? DateTime.now())) {
        startDateTime = dateTime ?? DateTime.now();
      }

      if (startDateTime != null) {
        var departuresAfterMidnight = await PlaneraResa.departures(stopAreaGid,
                startDateTime: startDateTime,
                directionGid: direction.gid,
                limit: state.limit ?? 20,
                timeSpanInMinutes: state.timeSpan?.clamp(0, 720),
                transportModes: transportModes,
                transportSubModes: transportSubModes)
            .suppress();

        result = departures
            .followedBy(departuresAfterMidnight
                    ?.where((d) => !result.any((e) => e.serviceJourney.gid == d.serviceJourney.gid)) ??
                [])
            .toList();
      }
    }

    var notes = <TS>[];

    if (result.any((d) => d.isTrain)) {
      await _addTrainInfo(result, departureBoardOptions, direction, notes, stopPosition, dateTime, stopAreaGid);
    }

    result.sort((a, b) {
      int cmp = a.time.compareTo(b.time);
      if (cmp != 0) return cmp;
      cmp = a.plannedTime.compareTo(b.plannedTime);
      if (cmp != 0) return cmp;
      if (a.arrival != b.arrival) return a.arrival ? -1 : 1;
      return a.serviceJourney.gid.compareTo(b.serviceJourney.gid);
    });

    if (result.length > 1) {
      var deltaTimes = <int>[];

      var previousDeparture = result.first;
      for (var departure in result.skip(1)) {
        var deltaTime = departure.time.difference(previousDeparture.time).inMinutes;
        deltaTimes.add(deltaTime);
        previousDeparture = departure;
      }

      deltaTimes.sort();
      var avgPeriod = truncatedMean(deltaTimes, 0.1);

      state.departureFrequency = 1.0 / avgPeriod;
    }

    if (!secondPassDone && !(result.isEmpty && !lastPass) && !streamController.isClosed) streamController.add(result);

    if (tsSubject != null) {
      if (!secondPass) state.ts = await ts;

      var filteredTs = state.ts?.where((ts) => isPresent(
          ts.startTime, ts.endTime, dateTime ?? DateTime.now(), result.lastOrNull?.time ?? dateTime ?? DateTime.now()));

      if (direction != null) {
        filteredTs = filteredTs?.where((ts) => ts.affectedLines
            .map((line) => line.gid)
            .toSet()
            .intersection(result.map((departure) => lineIdFromJourneyId(departure.serviceJourney.gid)).toSet())
            .isNotEmpty);
      }

      filteredTs = filteredTs?.sortTs(dateTime ?? DateTime.now());
      if (!tsSubject.isClosed) tsSubject.add((filteredTs ?? []).cast<TS>().followedBy(notes));
    }
  } catch (error, stackTrace) {
    if (kDebugMode) {
      print(error);
      print(stackTrace);
    }
    if (ignoreError) return;
    if (!streamController.isClosed) streamController.addError(error);
  }
}

Future<void> _addTrainInfo(List<Departure> result, DepartureBoardOptions departureBoardOptions, StopLocation? direction,
    List<TS> notes, LatLng position, DateTime? dateTime, String stopAreaGid) async {
  var (_, transportSubModes) = departureBoardOptions.transportModes(includeWalk: false);
  var trainStations = await TrainStations.get();
  if (trainStations == null) {
    _addTrafikverketUnreachableNote(notes);
    return;
  }
  var locationSignature = trainStations.locationSignatureByLocation(result.first.stopPoint.position);

  var trainDeparturesRequest = Trafikverket.getTrainStationBoard(result, locationSignature);
  var trainArrivalsRequest = departureBoardOptions.includeArrivals && direction == null
      ? Trafikverket.getTrainStationBoard(result, locationSignature, arrival: true)
      : null;
  var lateTrainsRequest = Trafikverket.getLateTrains(locationSignature, dateTime);

  String? directionSignature;
  if (direction != null) {
    directionSignature = trainStations.locationSignatureByLocation(direction.position);
  }
  var trainStationMessages =
      Trafikverket.getTrainStationMessage(locationSignature, dateTime, result.last.time, directionSignature);

  var trainActivities = (await trainDeparturesRequest)?.followedBy(await trainArrivalsRequest ?? []);

  if (trainActivities == null) {
    _addTrafikverketUnreachableNote(notes);
    return;
  }

  var lateTrains = await lateTrainsRequest;

  notes.addAll((await trainStationMessages ?? <TrafficImpact>[]));

  if (lateTrains != null && lateTrains.isNotEmpty) {
    var lateDepartures = lateTrains.where((t) => t.isDeparture);
    var lateArrivals = lateTrains.where((t) => t.isArrival);

    List<TrainAnnouncement> lateTrainActivities = [];

    Future<Iterable<Departure>?>? lateDepartureBoardRequest;
    if (lateDepartures.isNotEmpty) {
      lateDepartureBoardRequest = PlaneraResa.departures(
        stopAreaGid,
        directionGid: direction?.gid,
        startDateTime: lateDepartures.first.advertisedTimeAtLocation,
        timeSpanInMinutes: lateDepartures.last.advertisedTimeAtLocation
            .difference(lateDepartures.first.advertisedTimeAtLocation)
            .inMinutes,
        transportModes: {TransportMode.train},
        transportSubModes: transportSubModes,
      ).suppress();
    }

    Future<Iterable<Departure>?>? lateArrivalBoardRequest;
    if (lateArrivals.isNotEmpty && departureBoardOptions.includeArrivals && direction == null) {
      lateArrivalBoardRequest = PlaneraResa.arrivals(
        stopAreaGid,
        startDateTime: lateArrivals.first.advertisedTimeAtLocation,
        timeSpanInMinutes: lateArrivals.last.advertisedTimeAtLocation
            .difference(lateArrivals.first.advertisedTimeAtLocation)
            .inMinutes,
        transportModes: {TransportMode.train},
        transportSubModes: transportSubModes,
      ).suppress();
    }

    Departure? Function(Departure?, Departure) bestDepartureMatchFn(TrainAnnouncement lateDeparture) {
      Departure? bestDepartureMatch(bestMatch, current) {
        var scoreOfCurrent = lateDeparture.matchScore(current, trainStations);
        if (bestMatch == null && scoreOfCurrent >= 0) return current;
        if (bestMatch == null) return null;
        var scoreOfBestMatch = lateDeparture.matchScore(bestMatch, trainStations);
        return scoreOfCurrent > scoreOfBestMatch ? current : bestMatch;
      }

      return bestDepartureMatch;
    }

    var lateDepartureBoard = await lateDepartureBoardRequest;
    if (lateDepartureBoard != null) {
      for (TrainAnnouncement lateDeparture in lateDepartures) {
        var missingDeparture = lateDepartureBoard
            .where((d) =>
                d.isTrain &&
                d.plannedTime.isAtSameMomentAs(lateDeparture.advertisedTimeAtLocation) &&
                lateDeparture.locationSignature == locationSignature)
            .fold<Departure?>(null, bestDepartureMatchFn(lateDeparture));
        if (missingDeparture != null &&
            !result.any((d) => d.serviceJourney.gid == missingDeparture.serviceJourney.gid)) {
          result.add(missingDeparture);
          lateTrainActivities.add(lateDeparture);
        }
      }
    }

    var lateArrivalBoard = await lateArrivalBoardRequest;
    if (lateArrivalBoard != null) {
      for (TrainAnnouncement lateArrival in lateArrivals) {
        var missingArrival = lateArrivalBoard
            .where((a) =>
                a.isTrain &&
                a.plannedTime.isAtSameMomentAs(lateArrival.advertisedTimeAtLocation) &&
                lateArrival.locationSignature == locationSignature)
            .fold<Departure?>(null, bestDepartureMatchFn(lateArrival));
        if (missingArrival != null && !result.any((a) => a.serviceJourney.gid == missingArrival.serviceJourney.gid)) {
          result.add(missingArrival);
          lateTrainActivities.add(lateArrival);
        }
      }
    }

    trainActivities = trainActivities.followedBy(lateTrainActivities);
  }

  for (var group in result.indexed
      .where((dep) => dep.$2.isTrain)
      .groupListsBy((dep) => (dep.$2.plannedTime, dep.$2.arrival))
      .values) {
    final plannedTime = group.first.$2.plannedTime;
    final arrival = group.first.$2.arrival;

    var activities = trainActivities
        .where((act) => plannedTime == act.advertisedTimeAtLocation && arrival == (act.activityType == 'Ankomst'))
        .toSet();

    if (activities.isEmpty) continue;

    group.sortBy<num>((dep) => activities.map((act) => act.matchScore(dep.$2, trainStations)).max * -1);

    for (var (i, departure) in group) {
      if (activities.isEmpty) break;
      var activity = activities.reduce((bestMatch, current) =>
          current.matchScore(departure, trainStations) > bestMatch.matchScore(departure, trainStations)
              ? current
              : bestMatch);

      if (activity.matchScore(departure, trainStations) < 0) continue;

      activities.remove(activity);

      result[i].trainNumber = activity.advertisedTrainIdent;

      result[i].estimatedTime = activity.timeAtLocation ??
          activity.estimatedTimeAtLocation ??
          activity.plannedEstimatedTimeAtLocation ??
          activity.advertisedTimeAtLocation;
      result[i].stopPoint.plannedPlatform = activity.trackAtLocation;
      if (activity.deviation.contains('Spårändrat')) result[i].stopPoint.estimatedPlatform = activity.trackAtLocation;
      result[i].isCancelled |= activity.canceled;

      if (activity.deviation.isNotEmpty) result[i].deviation = activity.deviation;

      if (activity.timeAtLocation == null && (result[i].estimatedTime?.isBefore(DateTime.now()) ?? false)) {
        result[i].state = DepartureState.atStation;
      }

      setDepartureState(activity, result[i]);

      if (activity.timeAtLocation != null &&
          activity.isDeparture &&
          (result[i].estimatedTime?.isAfter(DateTime.now().subtract(const Duration(minutes: 15))) ?? false)) {
        result[i].state = DepartureState.departed;
      }

      result[i].deviation = ['${departure.serviceJourney.line.name} ${activity.advertisedTrainIdent}']
          .followedBy(result[i].deviation ?? []);
    }
  }
}

void _addTrafikverketUnreachableNote(List<TS> notes) {
  notes.add(Note('Kunde inte hämta information från Trafikverket'));
}

Widget departureBoardList(Iterable<Departure> departures, Color bgColor,
    {void Function(BuildContext, Departure)? onTap,
    void Function(BuildContext, Departure)? onLongPress,
    Stream<Iterable<TS>>? tsStream}) {
  if (departures.isEmpty) return SliverFillRemaining(child: noDataPage('Inga avgångar hittades'));
  return SliverPadding(
    padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 3),
    sliver: DiffUtilSliverList<Departure>(
      equalityChecker: (a, b) => a.serviceJourney.gid == b.serviceJourney.gid && a.plannedTime == b.plannedTime,
      items: departures.toList(growable: false),
      builder: (BuildContext context, Departure departure) {
        var lineIcon = StreamBuilder(
            stream: tsStream,
            builder: (context, snapshot) {
              var lineIcon = lineIconFromLine(departure.serviceJourney.line, bgColor, context);
              if (!snapshot.hasData) return lineIcon;

              var trafficSituations = snapshot.data!.whereType<TrafficSituation>().where((ts) =>
                  (ts.affectedLines.any((line) =>
                          line.gid == departure.serviceJourney.line.gid &&
                          ts.affectedStopPoints.any((stopPoint) => stopPoint.gid == departure.stopPoint.gid)) &&
                      !departure.isTrain &&
                      isPresent(ts.startTime, ts.endTime, departure.plannedTime, departure.time)) ||
                  ts.affectedJourneys.any((journey) => journey.gid == departure.serviceJourney.gid));

              if (trafficSituations.isEmpty) return lineIcon;

              var severity = trafficSituations.map((ts) => ts.severity).max;
              var line = departure.serviceJourney.line;

              return addSeverityIcon(lineIcon, severity, context, line, bgColor);
            });

        return Card(
            child: InkWell(
                onTap: onTap != null ? () => onTap(context, departure) : null,
                onLongPress: onLongPress != null ? () => onLongPress(context, departure) : null,
                child: Container(
                    constraints: const BoxConstraints(minHeight: 46),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: Row(children: [
                      Container(
                          constraints: const BoxConstraints(minWidth: 35 + 8),
                          child: simpleTimeWidget(
                              departure.plannedTime, departure.delay, departure.isCancelled, departure.state,
                              bold: false, multiline: true)),
                      Container(constraints: const BoxConstraints(minWidth: 28), child: getCountdown(departure)),
                      const SizedBox(width: 8),
                      lineIcon,
                      const SizedBox(width: 10),
                      Expanded(
                          child: departure.arrival
                              ? Row(
                                  children: [
                                    const Icon(Icons.arrow_back, size: 18),
                                    const SizedBox(width: 5),
                                    Expanded(
                                        child: highlightFirstPart(departure.getDirection(showOrigin: true),
                                            overflow: TextOverflow.fade)),
                                  ],
                                )
                              : highlightFirstPart(departure.getDirection(), overflow: TextOverflow.fade)),
                      const SizedBox(width: 10),
                      accessibilityIcon(departure.serviceJourney.line.isWheelchairAccessible, departure.estimatedTime,
                          margin: EdgeInsets.only(
                              right: departure.stopPoint.plannedPlatform.isNullOrEmpty
                                  ? 0
                                  : (departure.stopPoint.estimatedPlatform == null ? 5 : 10)),
                          transportMode: departure.serviceJourney.line.transportMode),
                      departure.stopPoint.estimatedPlatform != null
                          ? trackChange(departure.stopPoint.estimatedPlatform!)
                          : Text(departure.stopPoint.plannedPlatform ?? '')
                    ]))));
      },
      insertAnimationBuilder: (context, animation, child) => FadeTransition(
        opacity: animation,
        child: child,
      ),
      removeAnimationBuilder: (context, animation, child) => FadeTransition(
        opacity: animation,
        child: SizeTransition(
          sizeFactor: animation,
          child: child,
        ),
      ),
    ),
  );
}

StreamBuilder<Iterable<TS>> trafficSituationWidget(Stream<Iterable<TS>> stream) {
  return StreamBuilder<Iterable<TS>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return SliverToBoxAdapter(child: loadingPage());
        }
        if (!snapshot.hasData) {
          return SliverToBoxAdapter(child: noDataPage('Kunde inte hämta trafikinformation'));
        }
        return SliverSafeArea(
          sliver: trafficSituationList(snapshot.data!,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10), showAffectedStop: false),
        );
      });
}

class DepartureBoardState {
  int? timeSpan;
  int? limit;
  Iterable<TrafficSituation>? ts;
  double? departureFrequency;
  int? target;
}
