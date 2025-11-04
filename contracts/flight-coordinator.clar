;; Flight Coordinator Smart Contract
;; Manages drone flights, airspace coordination, and delivery verification

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-DRONE-NOT-FOUND (err u101))
(define-constant ERR-FLIGHT-NOT-FOUND (err u102))
(define-constant ERR-AIRSPACE-OCCUPIED (err u103))
(define-constant ERR-INVALID-STATUS (err u104))
(define-constant ERR-ALREADY-EXISTS (err u105))
(define-constant ERR-INVALID-COORDS (err u106))
(define-constant ERR-EMERGENCY (err u107))

;; Status codes
(define-constant STATUS-IDLE u1)
(define-constant STATUS-SCHEDULED u2)
(define-constant STATUS-IN-FLIGHT u3)
(define-constant STATUS-DELIVERED u4)
(define-constant STATUS-EMERGENCY u5)
(define-constant STATUS-CANCELLED u6)

;; Data Variables
(define-data-var drone-nonce uint u0)
(define-data-var flight-nonce uint u0)
(define-data-var delivery-nonce uint u0)

;; Data Maps
(define-map drones
  { drone-id: uint }
  {
    operator: principal,
    model: (string-ascii 50),
    max-range: uint,
    battery-level: uint,
    status: uint,
    current-location: { x: uint, y: uint },
    total-flights: uint,
    total-deliveries: uint,
    registered-at: uint,
    active: bool
  }
)

(define-map flights
  { flight-id: uint }
  {
    drone-id: uint,
    package-id: uint,
    origin: { x: uint, y: uint },
    destination: { x: uint, y: uint },
    scheduled-departure: uint,
    actual-departure: uint,
    arrival-time: uint,
    status: uint,
    distance: uint,
    airspace-allocated: bool,
    created-at: uint
  }
)

(define-map deliveries
  { delivery-id: uint }
  {
    flight-id: uint,
    package-id: uint,
    sender: principal,
    recipient: principal,
    delivered: bool,
    delivery-proof: (optional (string-ascii 100)),
    delivery-time: uint
  }
)

(define-map airspace-zones
  { zone-id: { x: uint, y: uint } }
  {
    occupied: bool,
    drone-id: uint,
    flight-id: uint,
    reserved-until: uint
  }
)

(define-map drone-by-operator
  { operator: principal }
  { drone-id: uint }
)

(define-map active-flights
  { drone-id: uint }
  { flight-id: uint, started-at: uint }
)

;; Private Functions
(define-private (is-drone-operator (drone-id uint) (caller principal))
  (match (map-get? drones { drone-id: drone-id })
    drone (is-eq (get operator drone) caller)
    false
  )
)

(define-private (calculate-distance (origin { x: uint, y: uint }) (dest { x: uint, y: uint }))
  (let
    (
      (dx (if (> (get x dest) (get x origin))
            (- (get x dest) (get x origin))
            (- (get x origin) (get x dest))))
      (dy (if (> (get y dest) (get y origin))
            (- (get y dest) (get y origin))
            (- (get y origin) (get y dest))))
    )
    (+ dx dy)
  )
)

;; Public Functions

;; Register a new drone
(define-public (register-drone (model (string-ascii 50)) (max-range uint))
  (let
    (
      (new-drone-id (+ (var-get drone-nonce) u1))
    )
    (asserts! (is-none (map-get? drone-by-operator { operator: tx-sender })) ERR-ALREADY-EXISTS)
    (asserts! (> max-range u0) ERR-INVALID-COORDS)
    
    (map-set drones
      { drone-id: new-drone-id }
      {
        operator: tx-sender,
        model: model,
        max-range: max-range,
        battery-level: u100,
        status: STATUS-IDLE,
        current-location: { x: u0, y: u0 },
        total-flights: u0,
        total-deliveries: u0,
        registered-at: stacks-block-height,
        active: true
      }
    )
    
    (map-set drone-by-operator
      { operator: tx-sender }
      { drone-id: new-drone-id }
    )
    
    (var-set drone-nonce new-drone-id)
    (ok new-drone-id)
  )
)

;; Schedule a flight
(define-public (schedule-flight
    (drone-id uint)
    (package-id uint)
    (origin { x: uint, y: uint })
    (destination { x: uint, y: uint })
    (departure-block uint)
  )
  (let
    (
      (drone (unwrap! (map-get? drones { drone-id: drone-id }) ERR-DRONE-NOT-FOUND))
      (new-flight-id (+ (var-get flight-nonce) u1))
      (distance (calculate-distance origin destination))
    )
    (asserts! (is-drone-operator drone-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status drone) STATUS-IDLE) ERR-INVALID-STATUS)
    (asserts! (<= distance (get max-range drone)) ERR-INVALID-COORDS)
    (asserts! (> departure-block stacks-block-height) ERR-INVALID-COORDS)
    
    (map-set flights
      { flight-id: new-flight-id }
      {
        drone-id: drone-id,
        package-id: package-id,
        origin: origin,
        destination: destination,
        scheduled-departure: departure-block,
        actual-departure: u0,
        arrival-time: u0,
        status: STATUS-SCHEDULED,
        distance: distance,
        airspace-allocated: false,
        created-at: stacks-block-height
      }
    )
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone { status: STATUS-SCHEDULED })
    )
    
    (var-set flight-nonce new-flight-id)
    (ok new-flight-id)
  )
)

;; Start flight
(define-public (start-flight (flight-id uint))
  (let
    (
      (flight (unwrap! (map-get? flights { flight-id: flight-id }) ERR-FLIGHT-NOT-FOUND))
      (drone (unwrap! (map-get? drones { drone-id: (get drone-id flight) }) ERR-DRONE-NOT-FOUND))
    )
    (asserts! (is-drone-operator (get drone-id flight) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status flight) STATUS-SCHEDULED) ERR-INVALID-STATUS)
    (asserts! (>= stacks-block-height (get scheduled-departure flight)) ERR-INVALID-STATUS)
    
    (map-set flights
      { flight-id: flight-id }
      (merge flight {
        status: STATUS-IN-FLIGHT,
        actual-departure: stacks-block-height
      })
    )
    
    (map-set drones
      { drone-id: (get drone-id flight) }
      (merge drone {
        status: STATUS-IN-FLIGHT,
        total-flights: (+ (get total-flights drone) u1)
      })
    )
    
    (map-set active-flights
      { drone-id: (get drone-id flight) }
      { flight-id: flight-id, started-at: stacks-block-height }
    )
    
    (ok true)
  )
)

;; Update drone location
(define-public (update-location (drone-id uint) (new-location { x: uint, y: uint }))
  (let
    (
      (drone (unwrap! (map-get? drones { drone-id: drone-id }) ERR-DRONE-NOT-FOUND))
    )
    (asserts! (is-drone-operator drone-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status drone) STATUS-IN-FLIGHT) ERR-INVALID-STATUS)
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone { current-location: new-location })
    )
    (ok true)
  )
)

;; Complete delivery
(define-public (complete-delivery
    (flight-id uint)
    (recipient principal)
    (delivery-proof (string-ascii 100))
  )
  (let
    (
      (flight (unwrap! (map-get? flights { flight-id: flight-id }) ERR-FLIGHT-NOT-FOUND))
      (drone (unwrap! (map-get? drones { drone-id: (get drone-id flight) }) ERR-DRONE-NOT-FOUND))
      (new-delivery-id (+ (var-get delivery-nonce) u1))
    )
    (asserts! (is-drone-operator (get drone-id flight) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status flight) STATUS-IN-FLIGHT) ERR-INVALID-STATUS)
    
    (map-set deliveries
      { delivery-id: new-delivery-id }
      {
        flight-id: flight-id,
        package-id: (get package-id flight),
        sender: tx-sender,
        recipient: recipient,
        delivered: true,
        delivery-proof: (some delivery-proof),
        delivery-time: stacks-block-height
      }
    )
    
    (map-set flights
      { flight-id: flight-id }
      (merge flight {
        status: STATUS-DELIVERED,
        arrival-time: stacks-block-height
      })
    )
    
    (map-set drones
      { drone-id: (get drone-id flight) }
      (merge drone {
        status: STATUS-IDLE,
        total-deliveries: (+ (get total-deliveries drone) u1),
        current-location: (get destination flight)
      })
    )
    
    (map-delete active-flights { drone-id: (get drone-id flight) })
    
    (var-set delivery-nonce new-delivery-id)
    (ok new-delivery-id)
  )
)

;; Report emergency
(define-public (report-emergency (drone-id uint) (location { x: uint, y: uint }))
  (let
    (
      (drone (unwrap! (map-get? drones { drone-id: drone-id }) ERR-DRONE-NOT-FOUND))
      (active (map-get? active-flights { drone-id: drone-id }))
    )
    (asserts! (is-drone-operator drone-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone {
        status: STATUS-EMERGENCY,
        current-location: location
      })
    )
    
    (match active
      flight-info
        (map-set flights
          { flight-id: (get flight-id flight-info) }
          (merge (unwrap! (map-get? flights { flight-id: (get flight-id flight-info) })
                         ERR-FLIGHT-NOT-FOUND)
            { status: STATUS-EMERGENCY })
        )
      true
    )
    (ok true)
  )
)

;; Update battery level
(define-public (update-battery (drone-id uint) (level uint))
  (let
    (
      (drone (unwrap! (map-get? drones { drone-id: drone-id }) ERR-DRONE-NOT-FOUND))
    )
    (asserts! (is-drone-operator drone-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (<= level u100) ERR-INVALID-COORDS)
    
    (map-set drones
      { drone-id: drone-id }
      (merge drone { battery-level: level })
    )
    (ok true)
  )
)

;; Cancel flight
(define-public (cancel-flight (flight-id uint))
  (let
    (
      (flight (unwrap! (map-get? flights { flight-id: flight-id }) ERR-FLIGHT-NOT-FOUND))
      (drone (unwrap! (map-get? drones { drone-id: (get drone-id flight) }) ERR-DRONE-NOT-FOUND))
    )
    (asserts! (is-drone-operator (get drone-id flight) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status flight) STATUS-SCHEDULED) ERR-INVALID-STATUS)
    
    (map-set flights
      { flight-id: flight-id }
      (merge flight { status: STATUS-CANCELLED })
    )
    
    (map-set drones
      { drone-id: (get drone-id flight) }
      (merge drone { status: STATUS-IDLE })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-drone-details (drone-id uint))
  (ok (map-get? drones { drone-id: drone-id }))
)

(define-read-only (get-flight-details (flight-id uint))
  (ok (map-get? flights { flight-id: flight-id }))
)

(define-read-only (get-delivery-proof (delivery-id uint))
  (ok (map-get? deliveries { delivery-id: delivery-id }))
)

(define-read-only (get-drone-by-operator (operator principal))
  (ok (map-get? drone-by-operator { operator: operator }))
)

(define-read-only (get-active-flight (drone-id uint))
  (ok (map-get? active-flights { drone-id: drone-id }))
)

(define-read-only (get-drone-status (drone-id uint))
  (match (map-get? drones { drone-id: drone-id })
    drone (ok (get status drone))
    ERR-DRONE-NOT-FOUND
  )
)

(define-read-only (check-airspace (zone { x: uint, y: uint }))
  (ok (map-get? airspace-zones { zone-id: zone }))
)

(define-read-only (get-drone-count)
  (ok (var-get drone-nonce))
)

(define-read-only (get-flight-count)
  (ok (var-get flight-nonce))
)

(define-read-only (get-delivery-count)
  (ok (var-get delivery-nonce))
)

;; title: flight-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

